# BeneDisk

A simple dual-pane file manager for macOS with a dark theme by default.

[Download for macOS (BeneDisk.dmg)](https://github.com/benedeksebok/benedisk/releases)

![The BeneDisk main window: two file panels, with a preview and details of the selected lake photo on the right](docs/images/copy.webp)

## Features

- **Two panels** sortable by name, size and date; folders always come first.
- **Preview sidebar:** the selected file's image, type, size and dates; dimensions and resolution for images, duration for video and audio, page count for PDFs.
- **Space:** macOS Quick Look. While it is open, the up and down arrows step through the list.
- **Copy and move** with a progress bar, a Stop button and one clear question on name conflicts, for files and folders alike: overwrite, overwrite all, overwrite all older, skip, skip all, rename or append. Overwriting a folder keeps its other files. The **Background** button (Enter) moves the operation to the bottom of the window, so you can keep using the app and even start another operation. Delete moves items to the Trash; where there is no Trash (for example on a network share), it deletes permanently after a separate confirmation.
- **Drag and drop** between the panels and Finder: copies by default, hold ⌘ to move.
- **Tabs** in both panels, up to 6 per panel. The app remembers them after a restart.
- **File search** including subfolders, with a result list that narrows as you type. Accents and case are ignored. With several words, each must appear in the name; `*` and `?` are wildcards, for example `*.pdf`.
- **Batch rename** with find and replace and numbering, with a live preview. In the name pattern `[N]` is the original name and `[C]` is the counter.
- **Open With** (right-click menu and File menu): opens the selected files in an app of your choice, the default app first, or any app via **Other…**. Tick **Set as default** at the bottom of the submenu before choosing an app to make it the default for that file type, so Enter and double-click open the file with it from then on.
- **ZIP** compression and extraction from the right-click menu. It never overwrites an existing file; it cannot extract password-protected archives.
- **Save state** (View menu, ⌘S): records the window position and size, the panel ratio, the open tabs and folders, the sorting, and the hidden files and sidebar settings. At launch the last saved state is always restored. Until you save, the app continues where you left off.
- **Themes and colors** (View › Colors): Dark, Light and Norton Commander themes, plus Liquid Glass Light and Liquid Glass Dark on macOS 26 or later. The app's own colors can be changed individually (in Liquid Glass, the bars, tabs and buttons are made of a system material and have no color setting). Changes show immediately, each theme keeps its own changes, and the original colors can be restored at any time.
- **Location picker:** drives, home folders, iCloud Drive, Dropbox, Google Drive and your favorite folders. In the **Edit Favorites…** window at the bottom of the menu, favorites can be renamed (the folder's own name does not change) and removed.

## Keyboard shortcuts

| Key | Action |
|---|---|
| Tab | switch between panels |
| Enter / double-click | open |
| Backspace or ⌘↑ | enclosing folder |
| ← / → (or Home / End) | jump to the top / bottom of the list |
| Space, F3 or ⌘3 | Quick Look |
| F4 or ⌘4 | edit |
| F5 / F6 (⌘5 / ⌘6) | copy / move to the other panel |
| ⇧F6 or ⇧⌘6 | rename; with several items selected, batch rename (also ⌃⌘R) |
| F7 or ⌘7 | new folder |
| F8 or ⌘8 | move to Trash; on a volume without a Trash, permanent delete after confirmation |
| ⌘X / ⌘C / ⌘V | cut, copy and paste files (also in the right-click menu). Copy works with Finder too; cut moves files only within the app |
| ⇧↑↓, ⌘ + click, ⌘A | select several items |
| ⌘F | find files; on a result, Enter jumps to the file in the panel, Space opens Quick Look |
| ⌘T / ⌘W | new tab / close tab (at the last tab, the window) |
| ⌃Tab / ⌃⇧Tab | next / previous tab |
| ⌘K | location menu with favorites in the active panel (↑↓, then Enter) |
| ⌘D | add the folder to favorites or remove it |
| ⌥⌘T | open Terminal in the active panel's folder (also with the icon next to the magnifying glass) |
| ⌘S | save state |
| F2, ⌘2 or ⌘? | help with keyboard shortcuts |
| ⇧⌘. | hidden files |
| ⇧⌘P | preview sidebar on/off |
| ⇧⌘G | go to folder |
| ⌘= | same folder in the other panel |
| ⌘U | swap the left and right panels, tabs included |
| ⌘[ / ⌘] | back / forward |

On a MacBook the F keys also need **fn**. Instead, press ⌘ with the same number (⌘5 = F5), turn on View › Function Keys Without fn, or turn on standard function keys in System Settings (the **Keyboard Settings…** button in the Help window opens it).

## Building

Requirements: macOS 13 or later, Xcode Command Line Tools. No external dependencies.

```sh
./build_app.sh             # dist/BeneDisk.dmg (the app is assembled in build/BeneDisk.app)
./build_app.sh --install   # also copies the app to /Applications
./run_tests.sh             # tests for file operations, renaming, ZIP and search
```

## Permissions

macOS asks for permission the first time you open the Desktop, Documents and Downloads folders and external and cloud drives. To avoid approving them one by one: System Settings › Privacy & Security › Full Disk Access. After rebuilding, macOS may ask again, because the app is not signed with a developer certificate.

## License

This project is available under the [MIT License](LICENSE).
