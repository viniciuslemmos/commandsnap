**English** · [Português](README.pt-BR.md) · [Español](README.es.md)

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/CommandSnap_Logo_Invertido.png">
    <img src="docs/brand/CommandSnap_Logo_Principal.png" alt="CommandSnap" width="420">
  </picture>
</h1>

**Capture without limits.** Native, lightweight, open-source screenshots and screen recording for Mac.

**[Download for Mac](https://github.com/viniciuslemmos/commandsnap/releases/latest)** · **[Website: commandsnap.app](https://commandsnap.app/)** · Free. macOS 14 or later, Apple silicon and Intel.

![CommandSnap editor with an annotated capture](docs/images/editor-en.webp)

## Features

- Capture the entire screen, an area or a window
- Global shortcuts and a menu bar menu
- Pin captures to the screen, floating above other windows
- Record the screen, a window or an area as MP4 or GIF, with your microphone and the sound of the Mac, and no watermark or time limit
- Copy text from anything on screen, read on your Mac with Apple's text recognition
- Floating thumbnail to edit, copy, save or drag into another app
- Editor with arrows, lines, shapes, text, numbering, blur and crop
- Open any image from your Mac in the editor, from the menu or with **Open With**
- Annotations stay editable: reopen a recent capture and pick up where you left off
- Backgrounds, margins, rounded corners and shadow for captures you are going to share
- Local history you can search and filter, with the app and window each capture came from
- Settings for shortcuts, the save folder, PNG or JPEG, the thumbnail, history size and opening at login
- Actions for the Shortcuts app
- English, Portuguese and Spanish, following your Mac's language

| Shortcut | Action |
|---|---|
| ⇧⌘3 | Capture the screen the pointer is on |
| ⇧⌘4 | Capture an area |
| ⇧⌘5 | Capture a window |
| ⌥⇧⌘3 | Capture with scrolling |
| ⌥⇧⌘4 | Capture the previous area again |
| ⌥⇧⌘5 | Capture with options |
| ⇧⌘2 | Copy the text or QR Code in an area |
| ⇧⌘6 | Record the screen; press it again to stop |

You can change them in **Settings… › Shortcuts**, from the menu bar menu.

While selecting, **Space** switches between area and window, and **Esc** cancels. To capture the highlighted window, click it or press **Return**.

**Capture with options** opens an area you can move and resize before capturing, with its exact size in pixels, locked proportions (such as 16:9) and a timer of 3, 5 or 10 seconds. It opens on the screen the pointer is on and remembers your last area. To use another screen, drag the area there or click on it.

**Capture with scrolling** turns a long page, conversation or table into a single image. Choose the area, scroll down or to the right at your own pace, and click **Done** or press **⌥⇧⌘3** again. Fixed headers and footers appear only once. If you scroll too fast, CommandSnap asks you to go back a little. Leave the scroll bar out of the area, since it moves along with the content.

In **Settings › Capture**, you can show a crosshair and a magnifier while choosing an area, or freeze the screen to capture something that is moving. The arrow keys move the pointer one point at a time, or ten with **Shift**.

Once you choose a background in the editor, the next captures get the same one, until you change or remove it. You can also turn this on or off in **Settings › Capture**, or just add a shadow to captured windows.

The default capture shortcuts are the same as those of the built-in macOS screenshots, which take priority. To use them in CommandSnap, open **System Settings › Keyboard › Keyboard Shortcuts… › Screenshots** and turn off the macOS ones.

## Editor

| Key | Tool | Key | Tool |
|---|---|---|---|
| V | Select | T | Text |
| A | Arrow | N | Numbering |
| L | Line | B | Blur |
| P | Pencil | S | Spotlight |
| H | Highlighter | C | Crop |
| R | Rectangle | O | Ellipse |

- Double-click the image to go back to Select from any tool. While cropping, it applies the crop.
- Lock the crop to a proportion in the bottom bar. It sticks to the edges and the center of the image; hold **⌘** to turn that off.
- Over text, the highlighter takes the height of the line and follows it. Turn off **Fit to Text** in the bottom bar to use the thickness you chose.
- Star a color in the palette to keep it in your favorites. Right-click any color to add or remove it.
- Hold **Shift** while drawing for squares, circles and 45° angles.
- In text, **Return** finishes and **Shift-Return** inserts a line break. Double-click with Select to edit it again.
- Text comes in seven styles: plain, outlined, on a colored box, on a contrasting box, serif, monospaced and handwritten. Choose one in the bottom bar.
- Arrows come in four styles: straight, double, curved and tapered. Drag the middle handle of a curved arrow to bend it.
- To edit an image you already have, choose **Open Image…** from the menu bar menu (**⌘O** in the editor), or right-click it in the Finder and choose **Open With › CommandSnap**. It opens editable files too. Your original file never changes: the editor works on a copy, kept in the history.
- To add another image, paste it with **⌘V**, drag it into the editor or press **⇧⌘I**. Drag a corner to resize it. Blur drawn over an added image hides it too.
- Rectangles and ellipses can be an outline, translucent (with the opacity you choose) or solid. Set the thickness to 0 to remove the outline of a filled shape. Hold **Shift** with the pencil or the highlighter for a straight line.
- Blur comes in three styles: soft, pixelated and a solid cover in the color you choose. Set the strength in the bottom bar; large text needs more. All of them discard what is underneath in the exported image.
- The spotlight darkens everything around it. Add as many as you need, and set how dark it gets in the bottom bar.
- Rotate with **⌘L** and **⌘R**, or flip the image from the bottom bar. Click the size next to it to resize the final image.
- The background button, in the bottom bar, puts the capture over a gradient, a plain color, an image or nothing at all, with the margins, corners, shadow and proportions you choose. **Center the content** evens out the space around what is in the capture, when its edges have a single color.
- **⇧⌘S** saves an editable file, to continue later or on another Mac. It keeps the original image, including what you blurred or cropped, so share a regular image if any of that is private.
- Right-click an item to move it up or down a layer. **Layers** lists them all, even the ones hidden behind others.
- Zoom with the controls in the bottom bar, by pinching, or with **⌘ + scroll**. **⌘0** shows the actual size and **⌘9** fits the window.
- **⌘C** copies, **⌘S** saves and **⌘Z** undoes. **Done** (**⌘Return**) closes the editor and brings back the thumbnail with your edits.

## Copy text

Press **⇧⌘2** and select an area to copy its text; the image isn't saved to the history. For a capture you already took, click **Select Text** in the thumbnail or the editor (**⇧⌘C**), drag over the words you want and press **⌘C**. Blurred and cropped parts can't be selected. In very large captures, a selection may stop at the edge of the part it started in; **Copy All** copies everything.

If the area has a QR Code, its content is copied instead of the text. When it is a web address, you can open it from the notice. In the editor, **Copy QR Code** appears next to the text options.

The first time CommandSnap opens, and again after a macOS update, macOS prepares its text recognition in the background, which can take a few minutes. After that, reading takes about a second or less for most selections.

## History

Choose **History…** from the menu bar menu, or press **⌘Y** in the editor, to see your captures by day. Filter them by kind, or search by app, window title, date or the text you added. Double-click to edit, drag into another app, or right-click to copy, save, pin, show in the Finder or delete.

Recordings are there too: play them, trim them again or copy the file. The history keeps the original of each one, which takes up space; **Settings › General** shows how much.

## Thumbnail

In **Settings › Thumbnail**, choose the side of the screen, the size and whether it closes on its own after a while. It waits while the pointer is over it, and pinned thumbnails never close by themselves. To close one yourself, swipe it off the screen with two fingers.

Closed one too soon? Choose **Reopen Last Thumbnail** from the menu bar menu. **Hide Thumbnails** takes them all out of the way until you show them again or take another capture.

## Record the screen

Press **⇧⌘6**, adjust the area and click **Record Area**, or choose the entire screen or a window. In the same bar, choose MP4 or GIF, the microphone, the sound of the Mac, whether clicks are highlighted, whether desktop icons and widgets are hidden, and a timer.

- While recording, pause, stop or discard from the small bar, which never shows up in the movie, or from the menu bar menu. The time is next to the menu bar icon. **⇧⌘6** also stops.
- The same bar shows how loud the microphone and the sound of the Mac are, and warns you if nothing comes from the microphone for a few seconds.
- The recording is saved to your screenshots folder as soon as you stop, and a thumbnail lets you play, copy or drag it into another app.
- **Trim** cuts the start and the end, with the same controls as QuickTime Player. The saved file is updated, and what you cut isn't in it any more. You can trim again, or go back to the whole recording, for as long as it is in the history.
- **Hide Notifications** keeps notifications out of recordings of the screen or an area. You still see them, and their sound can be recorded along with the sound of the Mac.
- GIFs have no sound, 15 images per second and up to 960 pixels on their longest side.
- In **Settings › Recording**, choose the resolution, 30 or 60 images per second, whether the pointer shows up, and the color, size and style of highlighted clicks. The largest size is 4096 × 2304.
- If the app quits unexpectedly, what was recorded is recovered the next time it opens.

## Pin to the screen

Click **Pin Thumbnail** to keep the thumbnail on screen after you copy or save, until you close it. Drag its edge to move it.

To keep the capture itself above other windows, click **Pin to Screen** in the editor. It doesn't take the focus from the app you're using.

- Drag to move it. Scroll, pinch or drag an edge to resize it.
- After you click it, the arrow keys move it one point at a time, or ten with **Shift**. Any other key gives the keyboard back to the app you're using.
- Right-click for more: copy, save, edit, actual size and opacity.
- Double-click to edit, and click the X to close. **Close Pinned Captures**, in the menu bar menu, closes them all.
- **Let Clicks Through**, in the right-click menu, makes clicks reach whatever is behind the capture. To undo it, choose **Make Pinned Captures Clickable** from the menu bar menu.

## Install

1. Download the `.dmg` file from the [latest version](https://github.com/viniciuslemmos/commandsnap/releases/latest) and open it.
2. Drag CommandSnap to **Applications** and open it from there. It lives in the menu bar.
3. When macOS asks, turn on CommandSnap in **System Settings › Privacy & Security › Screen & System Audio Recording**, then reopen the app.

The app is signed and checked by Apple. It can look for new versions on its own if you allow it, or whenever you choose **Check for Updates…** from the menu.

## Shortcuts app

CommandSnap adds two actions to the Shortcuts app: **Capture**, which starts any kind of capture, and **Edit Image**, which opens an image in the editor. Use them in your own automations, or run them with Siri or Spotlight.

## Build

Runs on macOS 14 or later. Building requires Xcode 26 or later.

```sh
scripts/build-app.sh
open build/CommandSnap.app
```

The first time, turn on CommandSnap in **System Settings › Privacy & Security › Screen & System Audio Recording**, then reopen the app.

To run the tests: `swift test`. To create the installer, see [Releasing](docs/RELEASING.md).

## Where files are stored

- **Saved screenshots:** `~/Pictures/CommandSnap`, or the folder you choose in Settings
- **History:** `~/Library/Application Support/CommandSnap/Captures`

The history automatically keeps the 100 most recent captures (you can choose from 10 to 500 in Settings), without encryption of its own. It stores the original images without annotations, including any parts you blurred or cropped out; images copied or saved from the editor don't contain those parts. To erase it, choose **Delete History…** from the menu. Your captures never leave your Mac: the only thing the app does online is check for new versions, in release builds and if you allow it.

## Project structure

- `Sources/CommandSnapCore`: model, history and export, with no user interface
- `Sources/CommandSnap`: the macOS app
- `Resources/Localizable.xcstrings`: interface text in all three languages

## Contributing

Bug reports, ideas, translations and code are welcome. See the [contributing guide](CONTRIBUTING.md).

## License

The code is licensed under the [GPLv3](LICENSE). The CommandSnap name, logo and icon are not covered by that license; see the [trademark policy](docs/legal/TRADEMARKS.md). Automatic updates use [Sparkle](https://sparkle-project.org), under the MIT license. Brand files are in [docs/brand](docs/brand).
