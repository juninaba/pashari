<img src="Pashari/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-256.png" alt="Pashari app icon" width="72" height="72">

# Pashari

Take screenshots and record short clips from the macOS menu bar.
Pashari stacks your captures in the corner like instant photos. Take a
few in a row, then hover over the pile to pick one. Copy it, save it or
drag it straight into a message.

**[Download Pashari][release]** · macOS 14 or later · [Installing](#installing) · [Shortcuts](#capture-shortcuts) · [Building from source](#building)

https://github.com/user-attachments/assets/48fbf163-80ed-4c2e-86e2-37b053bd7a95


[Capture a long page](#scroll-capture) in one PNG, [copy text](#copying-text)
from an image, or [mark up a screenshot](#annotating-screenshots) and
[pin it](#pinning-screenshots) above your work. You can also
[record a walkthrough](#recording) as an MP4 or a looping GIF.

## Installing

Pashari requires macOS 14 or later. It's in early development, so you may
see features here that haven't shipped yet.

1. Download the `.dmg` or `.zip` from the [latest release][release].
   Open the disk image or unzip the archive, then drag Pashari to Applications.
2. Open Pashari. Releases are signed ad hoc and aren't notarized by Apple.
   If macOS says it can't verify Pashari, dismiss the alert. If you trust
   the download, go to **System Settings → Privacy & Security**,
   click [Open Anyway](https://support.apple.com/en-us/102445) next to
   Pashari and confirm.
3. A small guide opens the first time. It helps you allow screen recording,
   shows the shortcuts and lets you take a first screenshot. If Pashari has
   to reopen for the permission, the guide continues where you left off. You
   can skip any step or close the guide for good.

Without the guide, press **⇧⌘2**, drag over part of the screen and release.
Click **Copy** on the thumbnail and paste with ⌘V, or click **Save** to put
a PNG on your Desktop. If macOS asks for screen recording access, enable
Pashari under **System Settings → Privacy & Security → Screen & System Audio
Recording**, then quit and reopen Pashari.

<details>
<summary>Updating Pashari or restoring screen recording access</summary>

Check your version in the **Settings** title bar. Each release has a
different signature, so macOS may ask for permission again after an update.
If capture stops working, remove Pashari with the − button under **Screen
& System Audio Recording**. Try a capture again, grant access, then quit
and reopen Pashari.

</details>

## Features

Screenshots and recordings wait in the [thumbnail pile](#thumbnails)
until you decide what to keep. If you only need the words on screen,
[Copy Text from Screen](#copying-text) sends them straight to the clipboard.

### Capture shortcuts

Choose a command from the camera menu or use a global shortcut.
The menu groups the commands under **Screenshot** and **Recording** and
shortens their names. [Settings](#settings) lists the full names, and you
can assign or change shortcuts there.

| Command | In the camera menu | Default shortcut | What to do |
| --- | --- | --- | --- |
| Capture Area | Screenshot → Area | ⇧⌘2 | Drag over part of the frozen screen. |
| Capture Window | Screenshot → Window | ⇧⌘3 | Click a window to capture it on its own. |
| Capture Fullscreen | Screenshot → Fullscreen | ⇧⌘4 | Capture the display under the pointer. |
| [Capture Scrolling Area](#scroll-capture) | Screenshot → Scrolling Area | — | Select a region and scroll to make one tall screenshot. |
| [Copy Text from Screen](#copying-text) | Screenshot → Copy Text from Screen | — | Drag over text or a QR code to copy it to the clipboard. |
| [Record Area](#recording) | Recording → Area | — | Draw or adjust a frame, then click Record. |
| [Record Window](#recording) | Recording → Window | — | Click a window to start recording it. |
| [Record Fullscreen](#recording) | Recording → Fullscreen | — | Record the display under the pointer immediately. |

Press Escape or right-click to cancel while selecting an area or window.
If a capture command is greyed out, check the top of the menu to see why.

macOS uses ⇧⌘3 and ⇧⌘4 for its own screenshots. [Settings](#settings) marks
the keys that are still turned on there. Click **Open Keyboard Settings** to
turn them off under **Keyboard Shortcuts → Screenshots**, or choose other
keys in Pashari.

### Thumbnails

<p align="center">
  <img src="docs/images/thumbnails.png" width="640" alt="Four captures stacked in the bottom-left corner of the desktop. The newest screenshot has buttons for Copy, Save, Annotate, Pin to Screen and Close.">
</p>

Hover over the pile to spread it out. The newest thumbnail stays where it
is, and the older ones line up above it. Run the pointer up the column and
it swells like the Dock: each capture grows to full size as you pass. Stop
at one and its buttons appear, level with the pointer.

Up to 24 captures spread out, fewer on a small screen. The badge counts the
whole pile. As you dismiss thumbnails, older ones come into view.

Each display has its own pile. Screenshots appear on the display you
captured. Recordings appear on the display under the pointer when you stop.

- **Copy** puts a full-resolution PNG or the recording file on the clipboard.
  If you copy something else while Pashari is preparing the file, the
  newer copy stays on the clipboard. Paste a copied recording before
  quitting Pashari.
- **Save** writes to the Desktop or the [folder you choose](#settings). If
  that folder is missing, Pashari asks for another one and keeps the capture.
- **Double-click** the photo to annotate a screenshot or play a recording.
  In the middle of the column the pointer is on the buttons, so click
  **Annotate** or **Play** there.
- **Drag** a capture into another app to share it directly. Take it by the
  picture, its border or any button but Close.

The thumbnail briefly shows **Copied** or **Saved** and fades away.
After a drag, it disappears once the other app accepts the file.

| Action | What happens to the capture |
| --- | --- |
| Close a thumbnail (×) | Pashari discards it. |
| Close the editor or player (⌘W) | It returns to the pile with your edits or trims applied. |
| Unpin (×) | It returns to the pile unless you already copied, saved or dropped it. |
| Quit Pashari | Pashari asks before discarding unsaved work. |

<details>
<summary>Where unsaved captures live and how to recover them</summary>

Working files live in `~/Library/Application Support/Pashari/PendingCaptures`,
which Pashari excludes from Time Machine. Quitting removes the current
session's files. After an interruption, the next launch offers to restore
remaining captures to the pile, discard them or decide later. Restoring
a recording also restarts any interrupted GIF conversion.

When you open the editor from a thumbnail, Pashari removes the screenshot's
working file. If Pashari quits unexpectedly while you edit, you may lose
the screenshot along with your changes. Press ⌘W to return the edited
image to the pile or click **Save** to keep it on disk.

</details>

### Scroll capture

1. Choose **Screenshot → Scrolling Area** from the camera menu. Select the
   scrolling content and leave out stationary sidebars. Fixed headers and
   footers appear once.
2. Wait for the bar to prompt you, then scroll down. The bar shows the size
   in points. An overview beside the selection shows everything captured so
   far, with a frame around the part in view. Without room for it, the bar
   previews the last part added instead. If Pashari loses your place, the
   border turns yellow, and so does the frame in the overview, which marks
   where to scroll back to. Then continue more slowly.
3. Click **Done** or press Return to finish. Escape cancels. If you clicked
   another app, click the bar to give it keyboard focus again.

Capture ends automatically when the image would exceed 30,000 pixels in
height, or sooner for very wide selections.

### Copying text

Pashari reads English and Japanese on your Mac and copies plain text.

- **On screen**, choose **Copy Text from Screen** and drag over the words you want.
- **In a screenshot**, right-click or Control-click its thumbnail and choose
  **Copy Text**. This also works for scroll captures and leaves the thumbnail open.

A message at the top of the screen confirms the result. Paste with ⌘V.

**Copy Text from Screen** also reads QR codes on a shared screen or in
a video. Pashari copies the contents of the codes it reads, one per line,
and skips duplicates and surrounding text. If the only result is a
supported HTTP or HTTPS address, the message shows it with an **Open**
button. Other addresses are copied without the button. Pashari never
opens a link by itself.

### Annotating screenshots

Click **Annotate** on a screenshot thumbnail. Crop the image, draw arrows,
lines, rectangles or ellipses, sketch with the pen, or add numbered steps
and multi-line text. Close the editor to return the image to the pile on
the editor's display.

The toolbar groups the tools by what they do: select, draw, hide and
adjust. Each tool has a key, also shown when the pointer rests on its button:

| Key | Tool | Key | Tool | Key | Tool |
| --- | --- | --- | --- | --- | --- |
| V | Select | L | Line | B | Blur |
| A | Arrow | P | Pen | X | Redact |
| R | Rectangle | T | Text | C | Crop |
| O | Ellipse | N | Number | I | Pick Color |

For sensitive details, choose **Redact** (the lines of text with black
bars, next to Blur) and drag over the entire name or address. Redact covers the
area in solid black. **Blur** softens the pixels underneath, more strongly
the taller the area, but only Redact is sure to leave nothing to recover.

- A redaction is see-through while you draw, move or resize it with the
  mouse, so you can check what it covers. It turns solid black when you let
  go.
- Correct the mark you just drew without leaving its tool: drag the blue dot
  in its middle to move it or a white dot to stretch it, or press Delete.
  Drag a number or text itself. Anywhere else, a drag draws the next mark.
- Use **Select** to move, resize or delete any mark, or double-click text to
  edit it. A colour or size you choose then changes the selected mark. With
  a drawing tool it is for the next one. Both are dimmed when they would
  change nothing, as with Blur or Crop. The next editor starts with both.
- Press an arrow key to move the selected mark by one point, or by ten with
  Shift.
- After dragging a crop, adjust it by its edges and corners, or drag inside
  to move it. Press Return, double-click or click **Crop** to apply it, or
  Escape to drop it. Copying, saving, pinning or closing applies it too.
- Zoom with ⌘+ and ⌘−, by pinching, or by scrolling with ⌘ held down. ⌘0
  goes back to the fitted view.
- Hold Shift to snap arrows and lines in 45° steps or draw squares and
  circles. This also works when dragging an endpoint or corner.
- Use ⌘Z to undo and ⇧⌘Z to redo. The crop and marks become part of the
  image when you copy, save or pin it, or when you close the editor.

#### Redacting repeated text

Draw a black box over the text with **Redact**, or use **Select** to pick
an earlier box. Click **Find Same Text** to look for other occurrences
within the current crop. Pashari searches on your Mac, even in long scroll
captures. It can match character variants such as 高橋 for 髙橋 and common
misreadings such as "Ilinois" for "Illinois".

The toolbar shows the text Pashari read under the box and the number of
matches. If it was read wrongly, matches may be missing: cancel and adjust
the box, or cover the rest yourself. When the text is shortened to fit, rest
the pointer on it to see all of it.

All matches start selected. Click a highlight to include or exclude it,
or move between matches with the left and right arrow keys and press
Space to toggle the current one.

Click **Redact** or press Return to apply the selected boxes. Escape cancels
the search. Once applied, ⌘Z removes the whole batch and leaves your
original box in place.

Check the result before sharing. Text recognition can miss a match or
misjudge its edges. You can resize a box with **Select** or draw another
one with **Redact**.

### Picking a colour

Choose **Pick Color** (the eyedropper) in the editor, or press I. A
magnifier follows the pointer and shows the pixel's colour as HEX, RGB and
HSL. Choose the format to copy in the toolbar; Pashari remembers it.

| To copy | Mouse | Keyboard |
| --- | --- | --- |
| One pixel | Click | Arrow keys to move by a pixel, then Return |
| The darkest colour nearby, such as the colour of dark text | Option-click | Option-Return |
| The average of an area | Drag | Shift with the arrow keys, then Return |

Hold Option while dragging for the darkest colour in the area. Press 1, 2
or 3 for HEX, RGB or HSL. Click the colour in the toolbar to copy it again,
for example in another format. ⌘C still copies the picture.

Codes are in sRGB. Colours only a wide-gamut display can show become the
closest sRGB colour. Pick Color reads the picture with your marks and crop
applied. A black box reads as black, never as what it covers.

### Removing a background

Right-click a screenshot thumbnail and choose **Remove Background**, or
click the magic wand in the editor. Pashari finds the subjects
on your Mac and shows a checkerboard where the background is transparent.

If it finds several subjects, it asks which ones to keep. Click a subject to
switch it on or off, or use the arrow keys and Space. Then click **Keep** or
press Return. Escape cancels. Subjects that touch may count as one; crop
around the one you want first.

The image keeps its dimensions and your marks stay editable. Press ⌘Z to
bring the background back. Copy or save the transparent PNG, or choose
**Pin to Screen** to float the cutout above your work without a frame.

### Pinning screenshots

Choose **Pin to Screen** from a thumbnail or the editor to keep a reference
above other apps, even in full-screen Spaces. You can pin several images.
Drag each one to move it without taking keyboard focus from your app.

Hover over a pin to see its controls. Click the magnifying glass for
**Zoom In**, **Zoom Out** or **Original Size**. Large images shrink to fit
the display. Scroll to zoom around the pointer or Option-scroll to adjust
opacity.

Copying, saving or dragging the PNG by its **Drag File** handle leaves the
pin in place. **Annotate** opens it in the editor. Pashari keeps pins out
of captures and hides them while you pick a window, record the screen or
scroll an area they overlap.

To clear every pin at once, choose **Unpin All … Screenshots** in the menu
bar menu. It appears while something is pinned and shows how many pins you
have. Images you have not copied, saved or dropped return to the thumbnails.

## Recording

The row under **Recording → Fullscreen** in the camera menu shows what the
next recording will use, such as **MP4 · Microphone On**. Open it to change
the format and audio sources. They are also in **Settings → Recording** and
on the **Record Area** bar. Pashari remembers them for all three recording
modes.

| Format | Picture | Sound |
| --- | --- | --- |
| MP4 (default) | H.264, up to 4,096 pixels on the longer side | Optional system audio and microphone, mixed to stereo AAC |
| GIF | Continuous loop, up to 15 fps and 1,280 pixels on the longer side | Silent |

System audio and the microphone are off by default. For window recordings,
system audio comes from that window's app. macOS asks for permission when
you first enable the microphone. GIF disables both controls until you
switch back to MP4.

### Start and stop

With **Record Area**, draw a frame on the live screen or reuse the last
one. Drag inside to move it, drag an edge or corner to resize it, or drag
outside to start over. Click Record, press Return or press the shortcut
again to start.

With **Record Window**, click a window to record it even if another app
covers it. The recording follows the window as you move or resize it,
keeps its original dimensions and ends when you close the window.
**Record Fullscreen** starts immediately on the display under the pointer.

Use your apps as usual. The recording includes the pointer and leaves out
Pashari's controls, thumbnails and sounds. The bar shows elapsed time and
file size. Click **Stop** on the bar, click the red stop icon in the menu
bar or press the same shortcut again. Recordings stop automatically after
**five minutes**.

### Trim and share

Click **Play** on the thumbnail and press ⌘T to trim with the yellow
handles. You can undo or redo trims and switch between MP4 and GIF for
just this clip before copying or saving.

For GIF, conversion starts after you stop. The size on the recording bar
is for the source MP4. While the thumbnail says **Converting to GIF…**,
you can click Copy or Save. To drag the file, wait for **GIF** and the
duration to appear. If conversion fails, click Copy or Save to try again.

## Settings

Choose **Settings** from the camera menu. If the icon is hidden, reopen
Pashari from Spotlight or Finder. If the first-launch guide appears,
finish or close it, then reopen Pashari to see Settings.

<p align="center">
  <img src="docs/images/settings.png" width="840" alt="Pashari Settings. General, Save Location, Sounds and Recording are on the left, with the Film camera sound, MP4 and system audio turned on. The five capture shortcuts and three recording shortcuts are on the right.">
</p>

| Section | What you can change |
| --- | --- |
| **General** | Launch at login and choose System, Light or Dark appearance. |
| **Save Location** | Choose a folder for screenshots and recordings. |
| **Sounds** | Turn on the **Film camera** shutter sound or the background removal sound. Both are off by default. Click ▶ next to **Film camera** to hear it again. |
| **Recording** | Choose MP4 or GIF and set the [audio sources](#recording) for MP4. |
| **Capture Shortcuts** | Assign keys to the five [screenshot and text commands](#capture-shortcuts). |
| **Recording Shortcuts** | Assign keys to record an area, a window or a full display. |

Choose **Open Save Folder** from the camera menu to see your captures in
Finder. Names like `pashari-20260728-bnan.png` encode the date and time so
files sort in capture order. If the folder is missing, for example because
its drive is disconnected, Pashari asks you to choose a folder before
saving. It never switches folders on its own.

## Building

Pashari is written in Swift. To build from source, use Xcode 26 or later
and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
GitHub Actions uses Xcode 27.2 for [tests](.github/workflows/ci.yml) and
[release builds](.github/workflows/release.yml).

Generate the Xcode project from `project.yml` in the repository root.

```sh
xcodegen generate
open Pashari.xcodeproj
```

Run the `Pashari` scheme in Xcode, or build and test in Terminal.

```sh
xcodebuild -scheme Pashari build
xcodebuild -scheme Pashari test
```

### Signing

The default build uses **Sign to Run Locally** and needs no Apple ID.
Its signature can change between builds, so macOS may ask for screen
recording access again. To use your own development certificate, copy the
example configuration and set `DEVELOPMENT_TEAM` in the ignored local file.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

## Sounds

The **Film camera** sound uses one click from
[Holga shuttersound](https://commons.wikimedia.org/wiki/File:Holga_shuttersound.ogg),
a public-domain recording of a Holga 120S by Doitashimashite, adjusted to
match the volume of the macOS screenshot sound.

Pashari synthesizes the background removal sound itself.

## License

[MIT](LICENSE)

[release]: https://github.com/juninaba/pashari/releases/latest
