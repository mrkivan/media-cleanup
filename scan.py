#!/usr/bin/env python3
"""Scan a drive for image and video files and save the result to drives/<drive name>.json.

Read-only: this never modifies the drive.

Usage: python3 scan.py /Volumes/SomeDrive
"""
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# Where scans are stored. The Mac app sets MEDIA_CLEANUP_DATA to ~/Library/Application Support/Media Cleanup
DATA_DIR = os.environ.get("MEDIA_CLEANUP_DATA") or HERE
DRIVES_DIR = os.path.join(DATA_DIR, "drives")

IMAGE_EXT = {"jpg", "jpeg", "png", "gif", "bmp", "heic", "webp", "tif", "tiff"}
VIDEO_EXT = {"mkv", "mp4", "flv", "avi", "mov", "vob", "mpg", "mpeg", "wmv", "3gp", "webm", "m4v", "ts"}
SKIP_DIRS = {".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100"}


def data_path(name):
    """JSON file for a drive, keyed by its volume name (the folder under /Volumes)."""
    safe = "".join(c if c.isalnum() or c in " ._-" else "_" for c in name).strip() or "drive"
    return os.path.join(DRIVES_DIR, safe + ".json")


def scan(root, progress=None):
    items = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            if name.startswith("._"):
                continue
            # Windows Recycle Bin "$I…" entries are tiny metadata files, not media
            if name.startswith("$I") and "$RECYCLE.BIN" in dirpath:
                continue
            ext = name.rsplit(".", 1)[-1].lower() if "." in name else ""
            if ext in IMAGE_EXT:
                kind = "image"
            elif ext in VIDEO_EXT:
                kind = "video"
            else:
                continue
            full = os.path.join(dirpath, name)
            try:
                st = os.stat(full)
            except OSError:
                continue
            items.append({
                "p": os.path.relpath(full, root).replace(os.sep, "/"),
                "s": st.st_size,
                "m": int(st.st_mtime),
                "k": kind,
                "e": ext,
            })
            if progress and len(items) % 250 == 0:
                progress(len(items))
    items.sort(key=lambda x: x["p"].lower())
    return items


def scan_drive(root, progress=None):
    """Scan `root` and write its JSON. Returns a short summary dict."""
    root = root.rstrip("/") or "/"
    if not os.path.isdir(root):
        raise FileNotFoundError(f"Drive not found: {root}")
    t = time.time()
    items = scan(root, progress)
    label = os.path.basename(root)
    data = {"drive": root, "label": label, "scanned": int(time.time()), "items": items}
    os.makedirs(DRIVES_DIR, exist_ok=True)
    out = data_path(label)
    tmp = out + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
    os.replace(tmp, out)
    imgs = sum(1 for i in items if i["k"] == "image")
    return {"label": label, "images": imgs, "videos": len(items) - imgs,
            "seconds": round(time.time() - t, 1), "file": out}


def migrate_legacy():
    """Move the old single-drive data.json into drives/ (one-time)."""
    old = os.path.join(HERE, "data.json")
    if not os.path.exists(old):
        old = os.path.join(DATA_DIR, "data.json")
    if not os.path.exists(old):
        return
    try:
        with open(old, encoding="utf-8") as f:
            label = json.load(f).get("label") or "drive"
        os.makedirs(DRIVES_DIR, exist_ok=True)
        new = data_path(label)
        if not os.path.exists(new):
            os.replace(old, new)
        else:
            os.remove(old)
    except (OSError, ValueError):
        pass


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: python3 scan.py /Volumes/DriveName")
    migrate_legacy()
    s = scan_drive(sys.argv[1], progress=lambda n: print(f"\r{n} files…", end="", flush=True))
    print(f"\rScanned {s['label']}: {s['images']} images, {s['videos']} videos in {s['seconds']}s -> {s['file']}")


if __name__ == "__main__":
    main()
