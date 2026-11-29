#!/usr/bin/env python3
"""Local server for the media cleanup page.

- Binds to 127.0.0.1 only (not reachable from other machines).
- Lists drives mounted under /Volumes and scans them on request (read-only).
- Serves files from a drive READ-ONLY (with HTTP Range support so videos can seek).
- Generates thumbnails on demand (images via sips, videos via ffmpeg).
- Never deletes or modifies anything on any drive.

Usage: python3 server.py [--port 8765]     (--port 0 picks a free port and prints it)
"""
import argparse
import hashlib
import json
import mimetypes
import os
import shutil
import subprocess
import sys
import threading
import urllib.parse
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

import scan as scanner

HERE = os.path.dirname(os.path.abspath(__file__))
VOLUMES = "/Volumes"
THUMBS = os.path.join(scanner.DATA_DIR, ".thumbs")
EXTRA_PATH = ["/opt/homebrew/bin", "/usr/local/bin"]  # apps launched from Finder get a minimal PATH
FFMPEG = shutil.which("ffmpeg") or next((p + "/ffmpeg" for p in EXTRA_PATH if os.path.exists(p + "/ffmpeg")), None)
SIPS = shutil.which("sips") or "/usr/bin/sips"
THUMB_SLOTS = threading.Semaphore(3)  # limit parallel thumbnail jobs on a USB drive
HIDDEN_VOLUMES = {"Recovery", "Preboot", "VM", "Update", "com.apple.TimeMachine.localsnapshots"}

SCANS = {}  # drive name -> {"running": bool, "count": int, "error": str|None, "summary": dict|None}
SCANS_LOCK = threading.Lock()

mimetypes.add_type("video/x-matroska", ".mkv")
mimetypes.add_type("video/mp4", ".m4v")
mimetypes.add_type("video/x-flv", ".flv")
mimetypes.add_type("video/mpeg", ".vob")


# ---------------------------------------------------------------- drives
def mount_table():
    """Map mount point -> (filesystem type, read_only) from `mount`."""
    table = {}
    try:
        out = subprocess.run(["/sbin/mount"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return table
    for line in out.splitlines():
        # "/dev/disk4s1 on /Volumes/MyDrive (ntfs, local, read-only, ...)"
        if " on " not in line or " (" not in line:
            continue
        point, _, opts = line.split(" on ", 1)[1].rpartition(" (")
        flags = [o.strip() for o in opts.rstrip(")").split(",")]
        table[point] = (flags[0] if flags else "", "read-only" in flags)
    return table


def drive_root(name):
    """Return /Volumes/<name> if it is a real mounted drive, else None. Blocks path tricks."""
    if not name or "/" in name or name.startswith(".") or name in HIDDEN_VOLUMES:
        return None
    root = os.path.join(VOLUMES, name)
    if not os.path.isdir(root) or os.path.realpath(root) == "/":
        return None
    return root


def saved_scan_meta(name):
    path = scanner.data_path(name)
    if not os.path.exists(path):
        return None
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        items = d.get("items", [])
        imgs = sum(1 for i in items if i.get("k") == "image")
        return {"scanned": d.get("scanned"), "images": imgs, "videos": len(items) - imgs,
                "bytes": sum(i.get("s", 0) for i in items)}
    except (OSError, ValueError):
        return None


def list_drives():
    mounts = mount_table()
    drives = {}
    try:
        names = sorted(os.listdir(VOLUMES))
    except OSError:
        names = []
    for name in names:
        root = drive_root(name)
        if not root:
            continue
        fs, ro = mounts.get(root, ("", False))
        try:
            st = os.statvfs(root)
            total, free = st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
        except OSError:
            total = free = None
        drives[name] = {"name": name, "path": root, "online": True, "fs": fs,
                        "writable": (not ro) and os.access(root, os.W_OK),
                        "total": total, "free": free}
    # previously scanned drives that are not plugged in right now
    if os.path.isdir(scanner.DRIVES_DIR):
        for fn in os.listdir(scanner.DRIVES_DIR):
            if not fn.endswith(".json"):
                continue
            try:
                with open(os.path.join(scanner.DRIVES_DIR, fn), encoding="utf-8") as f:
                    label = json.load(f).get("label")
            except (OSError, ValueError):
                continue
            if label and label not in drives:
                drives[label] = {"name": label, "path": os.path.join(VOLUMES, label), "online": False,
                                 "fs": "", "writable": False, "total": None, "free": None}
    out = []
    for name, d in drives.items():
        d["scan"] = saved_scan_meta(name)
        with SCANS_LOCK:
            s = SCANS.get(name)
            d["scanning"] = bool(s and s["running"])
        out.append(d)
    out.sort(key=lambda d: (d["scan"] is None, not d["online"], d["name"].lower()))
    return out


def start_scan(name):
    root = drive_root(name)
    if not root:
        return False, "Drive not connected"
    with SCANS_LOCK:
        if SCANS.get(name, {}).get("running"):
            return True, "already running"
        SCANS[name] = {"running": True, "count": 0, "error": None, "summary": None}

    def progress(n):
        with SCANS_LOCK:
            SCANS[name]["count"] = n

    def run():
        try:
            summary = scanner.scan_drive(root, progress)
            with SCANS_LOCK:
                SCANS[name].update(running=False, summary=summary,
                                   count=summary["images"] + summary["videos"])
        except Exception as e:  # report any failure to the page
            with SCANS_LOCK:
                SCANS[name].update(running=False, error=str(e))

    threading.Thread(target=run, daemon=True).start()
    return True, "started"


def quick_hash(full, chunk=1 << 20):
    """Fingerprint of size + first, middle and last 1 MB. Reads at most 3 MB, so it is fast on USB drives.
    Equal fingerprints mean the files are almost certainly identical."""
    size = os.path.getsize(full)
    h = hashlib.sha1(str(size).encode())
    with open(full, "rb") as f:
        for off in sorted({0, max(0, size // 2 - chunk // 2), max(0, size - chunk)}):
            f.seek(off)
            h.update(f.read(chunk))
    return h.hexdigest()


# ---------------------------------------------------------------- HTTP
class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw):
        super().__init__(*a, directory=HERE, **kw)

    def log_message(self, fmt, *args):
        pass  # keep the terminal quiet

    def params(self):
        url = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(url.query)
        return url.path, {k: v[0] for k, v in q.items()}

    def resolve(self, q):
        """Map ?d=<drive>&p=<relative path> to a real file on that drive; refuse anything outside it."""
        root = drive_root(q.get("d", ""))
        rel = q.get("p", "")
        if not root or not rel:
            return None
        root_real = os.path.realpath(root)
        full = os.path.realpath(os.path.join(root_real, rel))
        if not full.startswith(root_real + os.sep):
            return None
        return full if os.path.isfile(full) else None

    def do_GET(self):
        path, q = self.params()
        if path == "/api/drives":
            return self.send_json(list_drives())
        if path == "/api/scan-status":
            with SCANS_LOCK:
                s = dict(SCANS.get(q.get("d", "")) or {"running": False})
            return self.send_json(s)
        if path == "/api/data":
            f = scanner.data_path(q.get("d", ""))
            if not q.get("d") or not os.path.exists(f):
                return self.send_error(404, "Drive not scanned yet")
            return self.send_file_plain(f, "application/json")
        if path == "/api/qhash":
            full = self.resolve(q)
            if not full:
                return self.send_json({"error": "not available"}, 404)
            return self.send_json({"hash": quick_hash(full)})
        if path == "/file":
            return self.send_drive_file(self.resolve(q))
        if path == "/thumb":
            return self.send_thumb(self.resolve(q))
        if path in ("/", "/index.html"):
            return self.send_file_plain(os.path.join(HERE, "index.html"), "text/html; charset=utf-8")
        self.send_error(404)

    def do_POST(self):
        path, q = self.params()
        if path == "/api/scan":
            ok, msg = start_scan(q.get("d", ""))
            return self.send_json({"ok": ok, "message": msg}, 200 if ok else 400)
        self.send_error(404)

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_file_plain(self, full, ctype):
        with open(full, "rb") as f:
            body = f.read()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_drive_file(self, full):
        if not full:
            return self.send_error(404)
        size = os.path.getsize(full)
        ctype = mimetypes.guess_type(full)[0] or "application/octet-stream"
        start, end = 0, size - 1
        rng = self.headers.get("Range")
        if rng and rng.startswith("bytes="):
            a, _, b = rng[6:].split(",")[0].partition("-")
            try:
                if a:
                    start = int(a)
                    end = int(b) if b else end
                else:
                    start = max(0, size - int(b))
            except ValueError:
                return self.send_error(416)
            end = min(end, size - 1)
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.end_headers()
                return
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        else:
            self.send_response(200)
        length = end - start + 1
        self.send_header("Content-Type", ctype)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(length))
        self.end_headers()
        try:
            with open(full, "rb") as f:
                f.seek(start)
                left = length
                while left > 0:
                    chunk = f.read(min(1 << 20, left))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    left -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def send_thumb(self, full):
        if not full:
            return self.send_error(404)
        key = hashlib.sha1(f"{full}|{os.path.getsize(full)}".encode()).hexdigest()
        out = os.path.join(THUMBS, key + ".jpg")
        if not os.path.exists(out):
            os.makedirs(THUMBS, exist_ok=True)
            tmp = out + f".{threading.get_ident()}.tmp.jpg"
            ext = full.rsplit(".", 1)[-1].lower()
            is_video = (mimetypes.guess_type(full)[0] or "").startswith("video") or \
                ext in ("mkv", "flv", "vob", "wmv", "3gp", "ts")
            with THUMB_SLOTS:
                try:
                    if is_video and FFMPEG:
                        # A near-black frame compresses to a tiny JPEG; try other points in the video
                        best = None
                        for i, ss in enumerate(("120", "30", "600", "5", "0")):
                            cand = f"{tmp}.{i}.jpg"
                            subprocess.run([FFMPEG, "-y", "-loglevel", "error", "-ss", ss, "-i", full,
                                            "-frames:v", "1", "-vf", "scale=360:-2", cand],
                                           timeout=40, stdin=subprocess.DEVNULL)
                            if os.path.exists(cand) and os.path.getsize(cand) > 0:
                                if best is None or os.path.getsize(cand) > os.path.getsize(best):
                                    if best:
                                        os.remove(best)
                                    best = cand
                                else:
                                    os.remove(cand)
                                if os.path.getsize(best) > 4000:
                                    break
                        if best:
                            os.replace(best, tmp)
                    elif not is_video:
                        subprocess.run([SIPS, "-s", "format", "jpeg", "-Z", "360", full, "--out", tmp],
                                       timeout=40, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                except subprocess.TimeoutExpired:
                    pass
            if os.path.exists(tmp) and os.path.getsize(tmp) > 0:
                os.replace(tmp, out)
            else:
                if os.path.exists(tmp):
                    os.remove(tmp)
                return self.send_error(404)
        with open(out, "rb") as f:
            body = f.read()
        self.send_response(200)
        self.send_header("Content-Type", "image/jpeg")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "max-age=86400")
        self.end_headers()
        self.wfile.write(body)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8765)
    args = ap.parse_args()
    scanner.migrate_legacy()
    srv = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    port = srv.server_address[1]
    # When started by the Mac app, exit if the app goes away (so no server is left running)
    parent = os.environ.get("MEDIA_CLEANUP_PARENT")
    if parent:
        def watch():
            import time
            while os.getppid() == int(parent):
                time.sleep(2)
            os._exit(0)
        threading.Thread(target=watch, daemon=True).start()
    print(f"PORT={port}", flush=True)  # read by the Mac app
    print(f"Media cleanup running at http://localhost:{port}  (Ctrl+C to stop)", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
