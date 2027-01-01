# How Finder shows the disk image. Read by dmgbuild, which provides `defines`.
format = "UDZO"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
# No hide_extensions: it adds Finder info to the app, which breaks the app's
# signature.

# dmgbuild adds background@2x.png for Retina displays by itself.
background = "Scripts/dmg/background.png"
window_rect = ((200, 200), (660, 420))
icon_size = 128
text_size = 13
icon_locations = {
    "Pashari.app": (165, 174),
    "Applications": (495, 174),
}
