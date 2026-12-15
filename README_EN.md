<div align="center">

<img src="docs/assets/filedock-icon.png" width="72" height="72" alt="FileDock icon" />

# FileDock

[简体中文](README.md)　|　**English**

### Your files, within reach.

A native macOS file workspace that opens from the notch or a screen corner.<br />
Keep everyday folders, temporary files, document previews, and music controls close.

**[Download the latest release](https://github.com/Die-Xie/FileDock/releases/latest)**　·　[User guide (Chinese)](docs/GUIDE.md)　·　[Feedback & issues](https://github.com/Die-Xie/FileDock/issues)

macOS 13+　 /　 Apple Silicon & Intel　 /　 Chinese & English　 /　 Apache 2.0

</div>

![Native FileDock workspace with tabs, pinned shortcuts, and a file grid](docs/assets/showcase/workspace-en.webp)

<p align="center"><sub>Rendered from the current native interface with demonstration files and a presentation background. Appearance varies with macOS and your settings.</sub></p>

## Less searching, more doing

Give project references their own tab, with separate places for inspiration and everyday files. Move into the notch, use a screen corner, or press a shortcut to open the panel. Drag it out by the header to pin it while you organize.

Drop folders between tabs or at either end to create workspaces. Pin Favorites, Recents, Staging, and AirDrop at the top right, arrange them to suit your routine, or hide the entries you do not need.

## Collect first. Put away later.

![Native FileDock Staging view with file references and batch copy or move controls](docs/assets/showcase/staging-en.webp)

Collect files from different folders in **Staging**. Drop files on empty space to create a new group or onto an existing card to add them to it. Drag a card by its header to reposition it, or drag it out of a stack to either edge to start a new column. Drag it back into another column and the empty column closes automatically. Originals stay in place until you choose to move them.

**Local files are staged as references. Clearing the list does not delete the originals.** Paste files and images from the clipboard too; web images and temporary files supplied by apps are saved locally first. To send files to a nearby device, drop them onto **AirDrop**, then choose a recipient.

## See the details. Keep moving.

![Native FileDock column view with a document preview and playback bar](docs/assets/showcase/preview-en.webp)

Browse images in a grid, compare dates and sizes in a list, or explore folders and read documents in columns. Press Space for Quick Look or Enter to rename in place. Marquee selection, multiple-file dragging, copy and paste, and moving items to Trash follow familiar Finder conventions.

Right-click a folder to change its color label or add a symbol, emoji, or image icon. Changes appear in Finder too. The menu also includes Get Info, Compress, Duplicate, Make Alias, and Open in Terminal.

Keep **QQ Music, Apple's Music app, and NetEase Cloud Music** close. Track information sits in the notch and reveals controls on hover; a pinned floating panel uses a playback bar at the bottom. Real playback progress appears only when the player provides timing data.

## Make it fit your routine

| Your routine | Your options |
| --- | --- |
| Open quickly, put away easily | Notch hover or click, four screen corners, or global shortcuts, with continuous delay controls |
| Make room while organizing | Drag the panel out to pin it; optionally hide it during an outgoing file drag and reopen at the trigger |
| Stay focused in games and video | Full-screen and app restrictions, with optional temporary click activation |
| Find files your way | Filter by color or file type, customize type shortcuts, reorder tabs, and sort by list headers |
| Match your desktop | Choose light, dark, or system appearance independently for Liquid Glass and the solid theme |
| Keep your own setup | Switch Chinese and English instantly; save preferences locally and import or export configuration |

Large folders appear in batches while you remain free to switch workspaces. On a physical notch, adjust the pointer-entry threshold and optionally filter top-edge drags to avoid Mission Control conflicts.

## Start in three steps

1. **Install:** download `FileDock.zip` from the [latest release](https://github.com/Die-Xie/FileDock/releases/latest), extract it, and move `FileDock.app` to Applications.
2. **Add everyday files:** use **＋** to add folders or collections of file references and choose which shortcuts to show.
3. **Choose how to open:** by default, **⌘⌥↓** opens at the trigger and **⌘⌥→** opens beside your pointer. Reassign them in Settings, or use the notch or a screen corner.

No account is required. Workspaces and preferences stay on your Mac, and FileDock collects no usage telemetry. Releases are universal builds for Apple Silicon and Intel, signed but **not yet notarized by Apple**.

Liquid Glass uses the native effect on macOS 26 and blurred material on earlier systems. Connect players and manage permissions in Settings → Music; available information depends on the client. Preview formats depend on macOS Quick Look and installed extensions. Check for and install updates in Settings → About.

**[Read the full user guide (Chinese) →](docs/GUIDE.md)**

<details>
<summary>Development, builds, and releases</summary>

FileDock is built with Swift, AppKit, and SwiftUI. This repository contains the source code, tests, and release tools. Compiled applications are available in Releases.

The following technical documents and most earlier release notes are currently in Chinese:

- [Build from source and sign the app](docs/BUILDING.md)
- [Release workflow](docs/RELEASING.md)
- [Code quality and performance review](docs/QUALITY_REVIEW.md)
- [Release notes](docs/releases/)

**2.0.0** adds independent staging tabs alongside the pinned tray. Choose **+ → New Staging Tab…** to create one. You can insert a staging column by dragging a card between two columns. It also speeds up dragging in large folders, browsing Recents and saving settings. [Release notes](docs/releases/v2.0.0.md).

**1.36.5** fixes the Add Items picker flashing or disappearing and leaving the panel unable to hide automatically. Folder drops, undo/redo and natural type-bar transitions are retained. [Release notes](docs/releases/v1.36.5.md).

**1.36.3** stabilizes footer counts and type-filter alignment, keeping the More anchor fixed while retaining short micro-animations. [Release notes](docs/releases/v1.36.3.md).

**1.36.2** refines continuous tab and file transitions, coalesces selection saves and reuses directory snapshots to reduce switching stalls. [Release notes](docs/releases/v1.36.2.md).

**1.36.1** restores edge resizing and one-row tabs on narrow panels, fills type shortcuts from available types and improves menu return and post-drop selection. [Release notes](docs/releases/v1.36.1.md).

**1.36.0** adds customizable file-type filters. The footer “…” menu offers every type in the current panel, with the item count shown separately. [Release notes](docs/releases/v1.36.0.md).

**1.35.2** removes black notch blending in light mode while preserving the dark appearance. [Release notes](docs/releases/v1.35.2.md).

**1.35.1** refines Notch Extension with a softer start and one subtle overshoot that settles naturally, while preserving the unified file-drop fixes from 1.35.0. [Release notes](docs/releases/v1.35.1.md).

**1.34.1** applies the selected color when dropping files into a filtered view or onto a color button, with safe undo for supported color drops. [Release notes](docs/releases/v1.34.1.md).

**1.34.0** refines settings and shortcuts, adds light Liquid Glass, and separates hover enablement from its delay. [Release notes](docs/releases/v1.34.0.md).

**1.33.0** expands color-button hit areas and adds hover filtering and drag-to-label without moving files. [Release notes](docs/releases/v1.33.0.md).

**1.32.0** adds optional footer filtering by Finder color labels, combines it with name search, and removes the repeated footer path. [Release notes](docs/releases/v1.32.0.md).

**1.31.2** switches directly to the settled hover destination and improves continuous selection motion. [Release notes](docs/releases/v1.31.2.md).

**1.31.1** matches icon-only tab sizing and spacing to the right-hand shortcuts. [Release notes](docs/releases/v1.31.1.md).

**1.31.0** adds a foreground-app whitelist that allows normal activation even in full screen, while keeping existing rules for other apps. [Release notes](docs/releases/v1.31.0.md).

**1.30.4** fixes invisible filename tooltips and supports hovering over the icon, label, or cell padding when the name is truncated. [Release notes](docs/releases/v1.30.4.md).

**1.30.3** fixes filename tooltips failing to appear by bounding SwiftUI tracking regions and handling pointer movement after layout changes. [Release notes](docs/releases/v1.30.3.md).

**1.30.2** shows pointer-following tooltips only for truncated filenames in grid, list, columns, and preview titles, with tooltips updated after renaming. [Release notes (Chinese / English)](docs/releases/v1.30.2.md).

**1.30.1** adds notch-only top-edge drag filtering to prevent Mission Control conflicts, while preserving the full first-arrival movement from Finder to avoid rebound. [Release notes (Chinese / English)](docs/releases/v1.30.1.md).

**1.30.0** adds folder styling, system color labels, and Finder operations including Get Info, Compress, Duplicate, Make Alias, and Open in Terminal. [Release notes](docs/releases/v1.30.0.md).

**1.29.0** lets you create folder tabs by dropping folders between tabs or at either end, with an insertion line and release prompt. [Release notes](docs/releases/v1.29.0.md).

**1.28.1** adds continuous adjustment of notch pointer entry. Values above 100% require the pointer to move farther inward after fully entering. [Release notes](docs/releases/v1.28.1.md).

**1.28.0** adds Chinese and English interface switching and clearer activation settings for full screen and blocked apps. [Release notes](docs/releases/v1.28.0.md).

**1.27.0** allows temporary click activation in full screen or a blocked app, then restores the normal activation mode when that restriction ends. [Release notes](docs/releases/v1.27.0.md).

**1.26.2** supports dragging files to the system Trash and removes corresponding references from Favorites and Staging. [Release notes](docs/releases/v1.26.2.md).

**1.26.1** lets the panel close when a file is dragged out, then reopen when the same drag returns to the notch or configured corner. [Release notes](docs/releases/v1.26.1.md).

**1.26.0** can hide the panel during an outgoing file drag to uncover the destination beneath it. This behavior can be disabled in Settings. [Release notes](docs/releases/v1.26.0.md).

**1.25.1** adds Finder-style inline renaming: Return / Enter edits the selected filename and preserves its extension by default. [Release notes](docs/releases/v1.25.1.md).

**1.25.0** adds clipboard pasting for files and images, including Favorites and Staging, and supports Ctrl+C / Ctrl+V in the file area. [Release notes](docs/releases/v1.25.0.md).

**1.24.0** adds real playback progress for Music, hides progress when timing data is unavailable, and adds Quit to the Settings sidebar. [Release notes](docs/releases/v1.24.0.md).

**1.23.0** removes novelty animations and reorganizes Settings with sidebar categories and consistent groups for activation delays and file shortcuts. [Release notes](docs/releases/v1.23.0.md).

**1.22.1** restores panel dragging across empty header areas and adds continuous workspace hover delay adjustment with millisecond values and a single save after adjustment. [Release notes](docs/releases/v1.22.1.md).

**1.22.0** improves selection transitions for tabs, pinned entries, and view modes; reduces brief loading flashes; and resumes music text scrolling from its previous position after hover. Animations stay within lightweight feedback layers while file drag destinations and geometry remain stable. [Release notes](docs/releases/v1.22.0.md).

**1.21.5** completes gap and end drop zones for pinned icons and regular tabs, keeping insertion guidance aligned with the final position. [Release notes](docs/releases/v1.21.5.md).

**1.21.4** fully hides Favorites when unpinned and adds drag reordering with saved order for the top-right function icons. [Release notes](docs/releases/v1.21.4.md).

**1.21.3** fully hides Recents when unpinned and adds an AirDrop toggle to the ＋ menu that stays in sync with Settings. [Release notes](docs/releases/v1.21.3.md).

**1.21.2** supports dropping files directly onto AirDrop and makes Recents a checkbox option in the ＋ menu. [Release notes](docs/releases/v1.21.2.md).

**1.21.1** moves the AirDrop shortcut beside Favorites and lets you pin Recents at the top right. [Release notes](docs/releases/v1.21.1.md).

**1.21.0** introduces multiple music players and AirDrop, and fixes lost references during reordering while loading, configuration import races, and folder recognition fallbacks. [Release notes](docs/releases/v1.21.0.md).

**1.20.1** further improves Recents, batched persistence, and background file operations. [Review notes](docs/releases/v1.20.1.md).

**1.20.0** improves batched loading, background sorting, and refresh costs for folders containing tens of thousands of items. Application previews show only icons and information. [Release notes](docs/releases/v1.20.0.md).

**1.18.0** adds marquee selection and workspace switching during file drags, and fixes clipped shortcuts and menu-bar overlap when opening Quick Look or Settings. [Release notes](docs/releases/v1.18.0.md).

**1.18.1** adds original SVG staging, Quick Look window-level fixes, and more efficient icon loading during drags in response to user feedback. [Release notes](docs/releases/v1.18.1.md).

**1.17.1** fixes hangs caused by synchronous directory scans during hover switching. Initial loading, workspace changes, path navigation, and refreshes all use background loading. The current version offers a retry after five seconds without read progress, while allowing workspace switching. At most three actual reads can remain unfinished; timeout or cancellation does not release a slot while its system call is still running. Periodic refresh does not repeatedly retry timed-out folders. [Diagnosis and tests](docs/HANG_DIAGNOSIS.md).

</details>

---

<p align="center">
Made by <a href="https://github.com/Die-Xie">Diexie</a><br />
<sub>Copyright © 2026 Diexie. · <a href="LICENSE">Apache License 2.0</a></sub>
</p>
