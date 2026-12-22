**English** · [Português](README.pt-BR.md) · [Español](README.es.md)

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/CommandSnap_Logo_Invertido.png">
    <img src="docs/brand/CommandSnap_Logo_Principal.png" alt="CommandSnap" width="420">
  </picture>
</h1>

**Capture without limits.** Native, lightweight, open-source screenshots for Mac.

> Early development. There is no installer yet; you need to build it.

## Features

- Capture the entire screen, an area or a window
- Global shortcuts and a menu bar menu
- Floating thumbnail to edit, copy, save or drag into another app
- Editor with arrows, lines, shapes, text, numbering, blur and crop
- Annotations stay editable: reopen a recent capture and pick up where you left off
- Local history, with the app and window each capture came from
- Settings for shortcuts, the save folder, history size and opening at login
- English, Portuguese and Spanish, following your Mac's language

| Shortcut | Action |
|---|---|
| ⇧⌘3 | Capture the screen the pointer is on |
| ⇧⌘4 | Capture an area |
| ⇧⌘5 | Capture a window |

You can change them in **Settings… › Shortcuts**, from the menu bar menu.

While selecting, **Space** switches between area and window, and **Esc** cancels.

The default shortcuts are the same as those of the built-in macOS screenshots, which take priority. To use them in CommandSnap, open **System Settings › Keyboard › Keyboard Shortcuts… › Screenshots** and turn off the macOS ones.

## Editor

| Key | Tool | Key | Tool |
|---|---|---|---|
| V | Select | T | Text |
| A | Arrow | N | Numbering |
| L | Line | B | Blur |
| R | Rectangle | C | Crop |
| O | Ellipse | | |

- Hold **Shift** while drawing for squares, circles and 45° angles.
- In text, **Return** finishes and **Shift-Return** inserts a line break. Double-click with Select to edit it again.
- Arrows come in four styles: straight, double, curved and tapered. Drag the middle handle of a curved arrow to bend it.
- Zoom with the controls in the bottom bar, by pinching, or with **⌘ + scroll**. **⌘0** shows the actual size and **⌘9** fits the window.
- **⌘C** copies, **⌘S** saves and **⌘Z** undoes. **Done** (**⌘Return**) closes the editor and brings back the thumbnail with your edits.

## Build

Runs on macOS 14 or later. Building requires Xcode 26 or later.

```sh
scripts/build-app.sh
open build/CommandSnap.app
```

The first time, turn on CommandSnap in **System Settings › Privacy & Security › Screen & System Audio Recording**, then reopen the app.

To run the tests: `swift test`.

## Where files are stored

- **Saved screenshots:** `~/Pictures/CommandSnap`, or the folder you choose in Settings
- **History:** `~/Library/Application Support/CommandSnap/Captures`

The history automatically keeps the 100 most recent captures (you can choose from 10 to 500 in Settings), without encryption of its own. It stores the original images without annotations, including any parts you blurred or cropped out; images copied or saved from the editor don't contain those parts. To erase it, choose **Delete History…** from the menu. The app sends nothing over the internet.

## Project structure

- `Sources/CommandSnapCore`: model, history and export, with no user interface
- `Sources/CommandSnap`: the macOS app
- `Resources/Localizable.xcstrings`: interface text in all three languages

## Roadmap

- OCR, pinning captures to the screen, an installer and automatic updates

## License

The code is licensed under the [GPLv3](LICENSE). The CommandSnap name, logo and icon are not covered by that license. Brand files are in [docs/brand](docs/brand).
