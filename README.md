<img src="Pashari/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-256.png" alt="Pashari app icon" width="72" height="72">

# Pashari

A menu bar screenshot and screen recording app for macOS, written in Swift.

> **Status:** early development.

<p align="center">
  <img src="docs/images/thumbnails.png" width="640" alt="Four captures piled up like instant photos in the bottom-left corner of the screen. The newest lies on top, with buttons to copy, save, annotate, pin or close it, and a badge that counts four.">
</p>

## Features

- Capture an area, a window or the full screen, from the menu bar or with
  global hotkeys
- Scroll capture: pick an area, scroll its content, and get one tall
  picture of everything that scrolled past
- Text capture: drag over English or Japanese text on screen, and
  Pashari reads it on your Mac and copies it as plain text
- Record an area, a window or the full screen (optionally with system audio
  and the microphone) for up to five minutes, then trim, copy, save or drag
  the video like a screenshot
- A film camera's shutter sound for each screenshot, if you want it.
  Screenshots are silent until you pick it under Settings
- A floating thumbnail after each screenshot or recording, like an
  instant photo: copy, save, annotate, pin or play, drag it into another
  app, or close it. Captures pile up in the corner; rest the pointer on
  the pile to spread them out
- Pin screenshots above other apps while you work, including in full-screen
  Spaces. Keep several pins open and move or resize them independently
- An annotation editor: arrow, rectangle, ellipse, line, pen, multi-line
  text, numbered badges, blur, redaction, crop, with undo and redo
  - Redact hides names, email addresses and the like under a solid black
    box, painted into the picture you copy, save or pin
  - Select a mark to move, resize, restyle or delete it, or double-click
    text to edit it again
  - Hold Shift to snap arrows and lines in 45° steps, and for squares and
    circles, when drawing and when dragging an end or a corner
- Saves PNG files at full Retina resolution, and MP4 (up to 4,096 pixels on
  the longer side) or animated GIF (up to 1,280 pixels) files for recordings,
  to the Desktop or a folder of your choice. Open Save Folder in the menu bar
  opens it in the Finder
- Names files like `pashari-20260728-bnan.png` (or `.mp4` / `.gif`): the date,
  then the time of day as four letters, so sorting by name keeps them in the
  order taken

<p align="center">
  <img src="docs/images/editor.png" width="800" alt="The annotation editor. A screenshot of a web page lies like a print on a dotted desk, with numbered badges, a blurred email address, a box, an arrow and a label drawn on it. The tools, colours and sizes run along the top, next to Undo, Redo, Pin to Screen, Copy and Save.">
</p>

Up to five thumbnails lie on the pile, as many as fit on screen when
spread out. Older captures wait until space is available: copy, save, or
close thumbnails to reveal them.

Choose **Pin to Screen** on a screenshot thumbnail or in the annotation
editor. The editor includes your annotations and crop in the pin. A pin
opens at its original point size and uses the capture location when it fits.
Larger images, including long scroll captures, shrink to fit the display.
Drag the image to move it. Hover over it and click the magnifying glass
to **Zoom In**, **Zoom Out**, or return to **Original Size**. If the
original is larger than the screen, it scales to fit. You can also scroll
over the image to resize it, using two fingers on a trackpad. Hold Option
while scrolling to change opacity. These interactions leave keyboard
focus in the app you are using.

Hover over the pin to copy, save, annotate, drag the PNG to another app,
or unpin. Copy, Save and a completed drop leave the image on screen for
reference. Unpin returns a screenshot to the thumbnails until it has been
copied, saved or dropped. Annotate takes the pin into the editor. Closing
that editor returns the edited image to the thumbnails.

Pashari leaves pins out of screenshots, scroll captures and recordings.
Pins are also excluded from window selection, and hide while you pick a
window. During a scroll capture, overlapping pins hide temporarily so you
can scroll the selected area. Pins also hide during screen recording so
you can operate the apps beneath them.

Quitting asks for confirmation while unsaved work remains in thumbnails,
pins, editors or players.

Working files live under
`~/Library/Application Support/Pashari/PendingCaptures`, which is excluded
from Time Machine. Quitting removes the current session's files. If any
remain after an interruption, the next launch offers to restore them to
the thumbnail stack, discard them, or leave them for later.

Default hotkeys (change them under Settings):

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
  <img src="docs/images/settings.png" width="720" alt="Pashari Settings in two columns: on the left, launch at login, the folder captures are saved to, the shutter sound set to Film camera, the appearance, and recording settings with MP4 selected, system audio turned on and the microphone off; on the right, the hotkeys for capturing an area, a window and the full screen, with Capture Scrolling Area, Capture Text, Record Area, Record Window and Record Fullscreen unset.">
</p>

### Text capture

Choose Capture Text from the menu bar icon, or press its hotkey, and drag
over the text you want. When you let go, Pashari reads the text in the
area and copies it to the clipboard as plain text, ready to paste with ⌘V.
A message at the top of the screen says whether text was copied. Escape
or a right click cancels.

You can also right-click a screenshot thumbnail and choose **Copy Text** to
read text from a screenshot you already took, including scroll captures,
without dismissing the thumbnail.

Pashari reads English and Japanese, on your Mac.

### Scroll capture

Select the part of a window that scrolls, wait until the bar next to it
prompts you to scroll, then scroll it as usual.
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

Choose Record Area from the menu bar icon, or press its hotkey, and drag
a frame over the screen, which goes on as it is. Next time, the frame
starts where your last recording was; drag elsewhere to draw a new one.
Drag inside the frame to move it, or drag its edges and corners. Click
Record, press Return or press the hotkey again to start; Escape or a right
click cancels.

Choose Record Window, or press its hotkey, and click a window to start
recording it on its own, without whatever is in front of or behind it.
Escape or a right click cancels. The recording follows the window when you
move or resize it, and ends automatically if you close it.

Choose Record Fullscreen, or press its hotkey, to start recording the
entire display under the pointer.

While recording, your clicks, scrolls and keys go to your apps as usual.
To stop, click Stop on the bar, click the menu bar icon, which has
turned into a stop button, or press the hotkey again. A recording stops
by itself at five minutes.

- Choose MP4 or GIF from the Record Area bar or under Settings. Your choice
  is remembered and applies to area, window and fullscreen recordings.
- Recordings are silent until you turn on system audio or the microphone,
  either from the buttons on the Record Area bar or under Settings. Your
  choice is remembered and applies to area, window (recording that window's
  app audio) and fullscreen recordings when recording as MP4. GIF recordings
  are always silent. Turning the microphone on asks for the Microphone
  permission.
- The pointer is in the video. Pashari's bar, frame, thumbnails and
  sounds stay out.
- MP4 recordings use H.264 (with stereo AAC audio when sound is enabled)
  at the screen's full resolution, up to 4,096 pixels on the longer side.
  GIF recordings loop continuously at up to 15 frames per second and up to
  1,280 pixels on the longer side. Larger recordings are scaled down to fit,
  and a window recording keeps the size it started at if you resize the window.
- The bar shows how long the recording is, and how large its file is so
  far.
- In the thumbnail, Play opens the recording in a window where you can
  trim it with the yellow handles (⌘T), undo or redo trims, switch between
  MP4 and GIF, and copy or save it.
- Copy puts the file itself on the clipboard: paste it into Slack,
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
