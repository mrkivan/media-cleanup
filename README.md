<p align="center">
  <img src="assets/brand/tnm-logo-small.png" width="96" alt="Tech Next Masters">
</p>

<h1 align="center">Media Cleanup</h1>

<p align="center">
  Browse every photo and video on your external drives, find duplicates across drives,<br>
  and export a safe delete script. Free and open source macOS utility by <b>Tech Next Masters</b>.
</p>

---

## Why

External drives fill up with years of photos, movies and backups of backups. Media Cleanup scans a drive (read-only), shows you everything with thumbnails, finds copies, and lets you pick what to remove. It never deletes anything itself: it writes a script that moves the files to the Trash or Recycle Bin, so every step can be undone.

It also works with **NTFS drives that macOS mounts read-only**: plan the cleanup on your Mac, run the generated script on a Windows PC.

## Features

- **Drive picker**: every connected drive with its format (NTFS, exFAT, APFS, FAT32), space used, and read-only or writable status. Drives you scanned before stay browsable when unplugged.
- **Plug and unplug detection**: new drives show up automatically with a one-click scan.
- **Browse**: grid or list, folder tree with sizes, search, sort, size filter, image and video previews.
- **Duplicate finder**:
  - within a drive, and **across all scanned drives**
  - *Same name + size*, *Same size only*, or *Same title* (the same movie in different qualities)
  - **Check contents** fingerprints each copy (start, middle and end) before you trust a match
  - "Keep the copy on drive X, select the rest" in one click
- **Safe delete scripts**:
  - **Windows** (`.ps1`): sends files to the Recycle Bin, with `-DryRun` and a typed `YES` confirmation
  - **macOS** (`.sh`): moves files to the Trash on writable drives, with `--dry-run`
  - plain file list, and save/load of your selection
- **Private**: runs on your Mac only. A local server bound to `127.0.0.1`. No accounts, no tracking, nothing uploaded.

## Install

With Homebrew:

```bash
brew install --cask mrkivan/tap/media-cleanup
```

Optional, for video thumbnails:

```bash
brew install ffmpeg
```

Or download the latest `MediaCleanup-x.y.z.zip` from [Releases](https://github.com/mrkivan/media-cleanup/releases), unzip it, and drag **Media Cleanup** to Applications.

> **First launch:** this build is not notarized by Apple yet, so macOS may block it. Open **System Settings → Privacy & Security** and click **Open Anyway** next to Media Cleanup.

**Requirements:** macOS 13 (Ventura) or later, Apple Silicon or Intel. It uses Python 3, which ships with the Xcode Command Line Tools (Homebrew already installs them). Run `xcode-select --install` if you don't have them.

## How to use

1. Open **Media Cleanup** and click **Drives**, then **Scan drive**. Scanning only reads the drive.
2. Browse, preview, and tick the files you want gone. Or open **Duplicates** to find copies.
3. Click **Export**:
   - **Windows script** for NTFS or any drive you'll clean on a PC. Run it with `-DryRun` first.
   - **Mac script** for writable drives (exFAT, APFS, FAT32).
4. Empty the Recycle Bin or Trash to free the space.

## Build from source

```bash
git clone https://github.com/mrkivan/media-cleanup.git
cd media-cleanup
macapp/build.sh --install      # universal app → /Applications
```

To run it in a browser instead of the app window:

```bash
python3 server.py              # then open http://localhost:8765
```

| Part | Tech |
|---|---|
| App window | Swift + WebKit (`macapp/main.swift`) |
| Local server | Python 3 standard library (`server.py`, `scan.py`) |
| UI | One HTML file, vanilla JS, no build step (`index.html`) |
| Thumbnails | `sips` (built in) and `ffmpeg` (optional) |

Your scans and thumbnails are stored in `~/Library/Application Support/Media Cleanup/`.

## Support

- Email: [technextmaster@gmail.com](mailto:technextmaster@gmail.com)
- WhatsApp: [+880 1920-820604](https://wa.me/8801920820604)
- Issues: [github.com/mrkivan/media-cleanup/issues](https://github.com/mrkivan/media-cleanup/issues)
- Website: [tnm-landing.vercel.app](https://tnm-landing.vercel.app)

## License

[MIT](LICENSE) © 2026 Tech Next Masters
