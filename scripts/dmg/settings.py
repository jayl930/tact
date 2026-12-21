# The disk image's window, for dmgbuild. scripts/release.sh runs it like this:
#   dmgbuild -s scripts/dmg/settings.py -D app=build/release/Tact.app -D background=scripts/dmg/background.png Tact Tact-v1.0.0.dmg
# The background is 660x400 points; background@2x.png next to it is used on Retina screens.
# background.html is its source: open it in a browser and save the 660x400 box at 1x and 2x.
import os.path

application = defines["app"]  # noqa: F821
appname = os.path.basename(application)

format = "UDZO"
filesystem = "HFS+"
files = [application]
symlinks = {"Applications": "/Applications"}
# No hide_extension: the flag lands on the signed bundle and breaks codesign --strict. Finder hides .app anyway.

icon = os.path.join(application, "Contents", "Resources", "AppIcon.icns")
if not os.path.exists(icon):
    icon = None

background = defines["background"]  # noqa: F821
# 400 points of background plus the 32-point title bar.
window_rect = ((200, 160), (660, 432))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

# The two icons sit on the line in the background, on each side of the wave mark.
icon_size = 112
text_size = 12
icon_locations = {appname: (196, 184), "Applications": (464, 184)}
