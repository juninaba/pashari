<img src="Pashari/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-256.png" alt="Pashari app icon" width="72" height="72">

# Pashari

A menu bar screenshot and screen recording app for macOS, written in Swift.

> **Status:** early development. This README follows `main`, so some
> features and screenshots may be ahead of the latest release.

<p align="center">
  <img src="docs/images/thumbnails.png" width="640" alt="Four captures piled up like instant photos in the bottom-left corner of the screen. The newest lies on top, with buttons to copy, save, annotate, pin or close it, and a badge that counts four.">
</p>

## Features

- Capture an area, a window or the full screen, from the menu bar or with
  global hotkeys
- Scroll through an area to capture everything in one tall picture
- Copy English or Japanese text from an area of the screen or a screenshot
  thumbnail. Pashari reads the text on your Mac
- Record an area, a window or the full screen for up to five minutes.
  Trim and share the recording as an MP4 with optional system audio and
  microphone input, or as a silent animated GIF
- A film camera's shutter sound for each screenshot, if you want it.
  Screenshots are silent until you pick it under Settings
- A floating thumbnail appears after each screenshot or recording. Copy
  or save the capture, drag it into another app or close the thumbnail.
  You can also annotate or pin a screenshot, or play a recording
- Pin screenshots above other apps while you work, including in full-screen
  Spaces. Keep several pins open and move or resize them independently
- Annotate screenshots with arrows, rectangles, ellipses, lines, a pen,
  multi-line text and numbered badges. Blur, redact or crop parts of the
  picture, with undo and redo
- Save full-resolution Retina screenshots as PNG and recordings as MP4 or
  GIF to the Desktop or a folder of your choice. **Open Save Folder** in
  the menu bar opens it in the Finder
- File names like `pashari-20260728-bnan.png` (or `.mp4` / `.gif`) use the
  date followed by the time of day as four letters, so sorting by name
  keeps captures in the order taken

### Thumbnails

Each display has its own pile of thumbnails in the bottom-left corner.
For screenshots, the thumbnail appears on the display you captured.
For recordings, it appears on the display under the pointer when the
recording ends.

Rest the pointer on the pile to spread the thumbnails out like instant
photos. Each pile shows up to five, depending on how many fit. The badge
includes older captures waiting for room. Copy, save or close a thumbnail
to reveal the next one.

When you copy or save a capture from its thumbnail, the thumbnail briefly
shows **Copied** or **Saved** before fading away.

### Annotating screenshots

Choose **Annotate** on a screenshot thumbnail to open the editor.

- To cover a name or email address with solid black, choose **Redact**
  (the filled rectangle between Blur and Crop) and drag over the text.
- Select a mark to move or delete it. Drag any handles that appear to
  resize it. The colour and size controls apply to all marks except
  blurs and redactions. Double-click text to edit it again.
- Hold Shift to snap arrows and lines in 45° steps or draw squares and
  circles. This also works when you drag an endpoint or a corner.

When you copy, save or pin the screenshot, Pashari applies the crop and
makes your annotations part of the image. Closing the editor does the
same and returns the image to the pile on the editor's display. Make
any changes to individual marks before closing.

<p align="center">
  <img src="docs/images/editor.png" width="800" alt="The annotation editor with Redact selected between Blur and Crop. Solid black boxes cover the customer's name and email address, and the phone number is blurred.">
</p>

### Pinning screenshots

Choose **Pin to Screen** on a screenshot thumbnail or in the annotation
editor. A pin opens at its original point size and uses the capture
location when it fits. Larger images, including long scroll captures,
shrink to fit the display.

Drag the image to move it. Hover over it and click the magnifying glass
to **Zoom In**, **Zoom Out** or return to **Original Size** within the
display bounds. You can also scroll to zoom around the pointer, using
two fingers on a trackpad. Hold Option while scrolling to change opacity.
These actions leave keyboard focus in the app you are using.

To drag the PNG into another app, use **Drag File** between the
magnifying glass and **Unpin** (×). Copy, Save and a completed drop
leave the pin on screen. If you haven't copied, saved or dropped the
image, Unpin returns it to the thumbnails.

**Annotate** opens the pin in the editor. Closing that editor returns
the edited image to the thumbnails on the pin's display.

Pashari leaves pins out of screenshots, scroll captures and recordings.
Pins are also excluded from window selection, and hide while you pick a
window. During a scroll capture, overlapping pins hide temporarily so you
can scroll the selected area. Pins also hide during screen recording so
you can operate the apps beneath them.

### Unsaved captures

Quitting asks for confirmation while unsaved work remains in thumbnails,
pins, editors or players.

Working files live under
`~/Library/Application Support/Pashari/PendingCaptures`, which is excluded
from Time Machine. Quitting removes the current session's files. If any
remain after an interruption, the next launch offers to restore them to
the thumbnail stack, discard them, or leave them for later. If a GIF
conversion was interrupted, restoring the recording starts it again.

### Settings and hotkeys

You can change the default hotkeys under **Shortcuts** in Settings.

| Action             | Hotkey |
| ------------------ | ------ |
| Capture Area       | ⇧⌘2    |
| Capture Window     | ⇧⌘3    |
| Capture Fullscreen | ⇧⌘4    |

Capture Scrolling Area, Capture Text, Record Area, Record Window and Record
Fullscreen have no hotkey until you set one under Settings.

macOS uses ⇧⌘3 and ⇧⌘4 for its own screenshots. Turn those off under
System Settings > Keyboard > Keyboard Shortcuts > Screenshots so that
Pashari gets them.

Settings opens from the menu bar icon. If the icon is hidden, for example
behind the notch, open Pashari again from Spotlight or the Finder and
Settings appears.

<p align="center">
  <img src="docs/images/settings.png" width="720" alt="Pashari Settings with General and Recording on the left and Shortcuts on the right. Launch at login is on, captures go to the Desktop, and the shutter sound is Film camera. The format switch offers MP4 and GIF. MP4 is selected, with system audio on and the microphone off.">
</p>

### Text capture

Choose **Capture Text** from the menu bar or press its hotkey. Drag the
crosshair over the text and release to copy it. Press Escape or
right-click to cancel.

To read a screenshot you already took, right-click or Control-click its
thumbnail and choose **Copy Text**. This also works for scroll captures.
The thumbnail stays open so you can still annotate, copy or save the image.

In both cases, Pashari reads English and Japanese on your Mac and copies
plain text, ready to paste with ⌘V. A message at the top of the screen
tells you whether the text was copied.

### Scroll capture

Choose **Capture Scrolling Area** and drag the crosshair over the part of
a window that scrolls. Wait for the bar next to it to prompt you, then
scroll as usual.
Pashari records the area and adds whatever scrolls into view to the bottom
of the picture. The bar shows the picture's size so far in points, and a
preview of the part added last. Click Done or press Return to finish;
Escape cancels. After a click in another app, Return and Escape go to that
app until you click Pashari's bar again.

- A fixed header or footer inside the area, such as a toolbar, appears
  once, at the top or bottom of the picture.
- Leave out parts beside the content that do not scroll along, such as a
  sidebar: they keep Pashari from telling how far the content moved.
- If you scroll faster than Pashari can follow, it says so. Scroll back a
  little, and carry on more slowly.
- Capture ends automatically when the picture would grow past 30,000 pixels
  tall (less for very wide areas).

### Recording

Choose **Record Area** from the menu bar or press its hotkey. Drag the
crosshair to draw a frame over the live screen. Next time, the frame
starts where you last recorded. Drag inside the frame to move it, drag
an edge or corner to resize it, or drag outside to draw a new one.
Click Record, press Return or press the hotkey again to start. Press
Escape or right-click to cancel.

Choose **Record Window**, or press its hotkey, and click a window to start
recording it on its own, without whatever is in front of or behind it.
Escape or a right click cancels. The recording follows the window when you
move or resize it, and ends automatically if you close it.

Choose **Record Fullscreen**, or press its hotkey, to start recording the
entire display under the pointer.

While recording, your clicks, scrolls and keys go to your apps as usual.
To stop, click Stop on the bar, click the menu bar icon, which has
turned into a stop button, or press the hotkey again. A recording stops
by itself at five minutes.

- Choose **MP4** (the default) or **GIF** on the Record Area bar or under
  **Recording** in Settings. Pashari remembers your choice for all three
  recording modes.
- For MP4, you can turn on system audio, the microphone or both in the
  same places. Both are off by default. For a window recording, system
  audio comes from that window's app. The first time you turn on the
  microphone, macOS asks for permission.
- GIF recordings are silent. Choosing GIF disables the audio controls.
  Switch back to MP4 before recording to use your previous audio settings.
- The pointer is in the video. Pashari's bar, frame, thumbnails and
  sounds stay out.
- MP4 recordings use H.264 (with stereo AAC audio when sound is enabled)
  at the screen's full resolution, up to 4,096 pixels on the longer side.
  GIF recordings loop continuously at up to 15 frames per second and up to
  1,280 pixels on the longer side. Larger recordings are scaled down to fit,
  and a window recording keeps the size it started at if you resize the window.
- The bar shows elapsed time and the size of the MP4 so far. If you chose
  GIF, Pashari converts the recording after you stop.
- While the thumbnail shows **Converting to GIF…**, you can click Copy
  or Save. To drag the file into another app, wait for **GIF** and the
  duration to appear. If conversion fails, click Copy or Save to try again.
- Click **Play** on the thumbnail to open the recording. Press ⌘T and
  drag the yellow handles to trim it. You can undo or redo trims and
  choose MP4 or GIF for just this recording before copying or saving.
  Closing the player returns the recording to the thumbnails with your
  trims and chosen format.
- **Copy** puts the file itself on the clipboard. Paste it into Slack,
  Messages, Finder or a browser. Pashari keeps the file until it quits.

## Installing

Pashari needs macOS 14 or later.

Download `Pashari-<version>.dmg` from the
[latest release](https://github.com/juninaba/pashari/releases/latest),
open it, and drag Pashari to Applications. Or download the `.zip` there,
unzip it, and move Pashari to Applications. Settings shows the version
you have under its title.

Releases are not signed with an Apple Developer ID or notarized by Apple,
so macOS blocks each new version the first time you open it:

1. Open Pashari. macOS says it cannot verify Pashari; close the message
   without moving Pashari to the Trash.
2. Open System Settings > Privacy & Security, scroll down to Security, and
   click Open Anyway next to the message about Pashari. The button stays
   for about an hour after you tried to open Pashari.
3. Confirm that you want to open it. macOS may ask for your login password.

From then on Pashari opens like any other app.

The first capture asks for the Screen Recording permission. Grant it in
System Settings, then quit and reopen Pashari.

Without a Developer ID, each release has a signature of its own, so macOS
treats an update as a different app and does not carry the Screen
Recording permission over. After updating, select Pashari under System
Settings > Privacy & Security > Screen & System Audio Recording, remove it
with the − button, and take a capture. macOS then asks for the permission
as it did the first time: turn Pashari on, then quit and reopen it.

## Building

Building needs Xcode 26 or later and
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
The Xcode project is not checked in. It is generated from `project.yml`:

```sh
xcodegen generate
open Pashari.xcodeproj
```

Then build and run the `Pashari` scheme. From the command line:

```sh
xcodebuild -scheme Pashari build
xcodebuild -scheme Pashari test
```

### Signing

By default the app is signed ad-hoc ("Sign to Run Locally"), so it builds
without an Apple ID.

macOS ties the Screen Recording permission to the code signature, and an
ad-hoc signature changes on every build, so you would have to grant the
permission again after each build. To avoid that, sign with your own
development certificate:

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

and put your team ID in `Config/Local.xcconfig`. That file is git-ignored.

## Sounds

The shutter sound is cut from
[Holga shuttersound](https://commons.wikimedia.org/wiki/File:Holga_shuttersound.ogg),
a Holga 120S that Doitashimashite recorded and gave to the public domain.
It was cut to one shot and turned down to the loudness of macOS's own
screenshot sound.

## License

[MIT](LICENSE)
