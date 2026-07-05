# iPhone Syncronizer

A lightweight native macOS app for browsing and copying photos and videos off an iPhone over USB — no iCloud, no Photos.app import, no cloud round-trips. Built with SwiftUI and Apple's [ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore) framework.

> Plug in your iPhone, pick the media you want, and pull it straight to a folder on your Mac.

## Features

- **Direct USB access** — reads media directly from the device's camera catalog; nothing is uploaded or synced through the cloud.
- **Folder tree browsing** — navigate the device's `DCIM` structure, or select the root to see everything at once.
- **Library shortcuts** — jump straight to Camera Roll, All Media, iPhone Photos, iPhone Videos, or Other Files.
- **iPhone folder shortcuts** — detected device folders such as `DCIM/100APPLE` are shown as direct sidebar entries, with the full tree still available below.
- **Photos-style date browsing** — Camera Roll, iPhone Photos, and iPhone Videos open grouped by day, with folder and type grouping still available.
- **Grouped browsing** — switch between Dates, original iPhone folders, or media types.
- **Search and sort** — find files by name, folder, or type, then sort by date, name, size, or folder.
- **Organized sync output** — by default, copied files are separated into `iPhone Photos`, `iPhone Videos`, and `Other Files`, while preserving the iPhone folder tree.
- **Live Photo aware** — the paired `.MOV` motion clips are detected and excluded from the Videos filter so you don't get duplicates.
- **Thumbnails & preview** — a three-column layout with on-demand thumbnails and temporary local playback for selected videos.
- **No duplicate Live Photos** — Live Photo motion sidecars are hidden from the main gallery, but are included when syncing their selected still photo.
- **Concurrent downloads** — up to 4 files transfer in parallel, with live per-file progress and an overall transfer-speed readout.
- **Skip-existing** — files already present in the destination folder are skipped instead of re-downloaded.
- **Reliable item counts** — content enumeration is debounced and reconciled from multiple sources, so the catalog count converges on the true total instead of flickering with the device's lazy loading.

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode 15 or later (Swift 5)
- An iPhone (or iPad) connected via USB. Unlock the device and tap **Trust** when prompted.

## Building & Running

```bash
git clone https://github.com/thechandanbhagat/iphone-syncronizer.git
cd iphone-syncronizer
open iPhoneSyncronizer.xcodeproj
```

Then build and run the `iPhoneSyncronizer` scheme (⌘R) from Xcode.

Or build from the command line:

```bash
xcodebuild -project iPhoneSyncronizer.xcodeproj \
  -scheme iPhoneSyncronizer \
  -configuration Debug \
  -destination 'platform=macOS' build
```

> **Note:** Quit Photos.app and Image Capture before connecting — they can hold an exclusive session on the device and block access.

## How it works

| Component | Responsibility |
| --- | --- |
| `DeviceManager` | Discovers connected cameras via `ICDeviceBrowser`, opens a session, and builds the folder/file tree from the device's content catalog. |
| `SyncManager` | Queues selected files, creates the requested output folder structure, and drives concurrent downloads through `ICCameraDevice`, tracking progress and transfer speed. |
| `FolderNode` / `MediaFile` | Model types for the folder hierarchy, original iPhone folder paths, media categories, and individual media items. |
| `ContentView` | The SwiftUI three-column UI: device + smart-library sidebar, grouped/searchable file list, sync controls, and preview pane. |

iPhones enumerate their content **lazily and asynchronously** over USB. Rather than snapshotting the catalog at a single moment (which yields inconsistent counts), `DeviceManager` debounces rebuilds until enumeration settles and reconciles the recursive content walk with the incremental item stream, so the final count is stable and complete.

## Usage

1. Connect and unlock your iPhone; tap **Trust** if asked.
2. Select the device in the sidebar and wait for the catalog to load.
3. Start in Camera Roll, use the Browse shortcuts for All Media, iPhone Photos, iPhone Videos, or Other Files, or pick a specific iPhone folder from the sidebar.
4. Camera Roll opens grouped by date; switch grouping between Dates, Folders, and Types, and use search or sort to narrow the list.
5. Select the files you want, choose a destination folder, pick an organization mode, and start the sync.

The default organization mode is **Type + Folder**. It creates a clean output layout like:

```text
Chosen Folder/
  iPhone Photos/
    DCIM/
      100APPLE/
  iPhone Videos/
    DCIM/
      100APPLE/
  Other Files/
    DCIM/
      100APPLE/
```

Other modes are available from the sync bar: **Type Only**, **Original Folders**, and **Single Folder**.

USB browsing uses the iPhone camera catalog exposed by ImageCaptureCore. Camera Roll and the device folders are available, but iOS may not expose every custom Photos album or album membership over USB.

## Troubleshooting

### "iPhoneSyncronizer is damaged" or "can't be opened because it is from an unidentified developer"

The release DMG is **ad-hoc signed but not notarized** (it isn't built with a paid Apple Developer ID), so macOS Gatekeeper quarantines it on first launch. The app is fine — you just need to tell macOS to trust it. Pick either option:

- **Right-click to open:** In Finder, right-click (or Control-click) **iPhoneSyncronizer.app** → **Open** → **Open** in the dialog. You only need to do this once.
- **Remove the quarantine flag** from Terminal:
  ```bash
  xattr -dr com.apple.quarantine /Applications/iPhoneSyncronizer.app
  ```

If macOS still blocks it, open **System Settings → Privacy & Security**, scroll to the Security section, and click **Open Anyway** next to the iPhoneSyncronizer message.

### "Device busy" or the device won't open

Quit **Photos.app** and **Image Capture** before connecting — they can hold an exclusive session on the device and block access. Then unlock the iPhone and tap **Trust**.

### Building from source instead

If you'd rather not use the prebuilt DMG, you can [build and run it yourself](#building--running) — apps you build locally are signed with your own machine and won't trigger the Gatekeeper warning.

## License

Released under the [MIT License](LICENSE).
