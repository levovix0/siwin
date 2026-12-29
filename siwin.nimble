version       = "1.2.0"
author        = "levovix0"
description   = "Cross-platform window creation and event handling library"
license       = "MIT"
srcDir        = "src"

requires "nim >= 2.0"
requires "chroma >= 1.0.0"
requires "vmath >= 3.0.0"

# note: require platform dependencies only if it is the platform on which userprogrammer works.
#       ask a userprogrammer to install specific platform dependencies if cross compiling.

when defined(windows):
  requires "winim >= 3.6"  # todo: integrate part of winim used by siwin (full winim dependency is HUGE)

when defined(macosx):
  requires "darwin#30d16cf0983124057a57553a0f1f9fd5df525f84"  # todo: integrate this into siwin also, for symmetry

feature "siwin_examples":
  requires "opengl"
  requires "nimgl"
  requires "pixie"
  requires "sdl2"
  requires "https://github.com/planetis-m/vulkan#b223dc9"

feature "siwin_examples_opengl_es":
  requires "fusion"
  requires "shady == 0.1.4"

feature "android":
  requires "https://github.com/levovix0/dali"
  requires "https://github.com/levovix0/marco >= 0.1.2"
  requires "jnim >= 0.5.2"
  requires "https://github.com/yglukhov/android"


when fileExists("src/siwin/build_utils/tasks.nim"):
  include "src/siwin/build_utils/tasks.nim"

when fileExists("src/siwin/build_utils/android.nim"):
  import "src/siwin/build_utils/android.nim"
  when fileExists("src/siwin/build_utils/androidTasks.nim"):
    include "src/siwin/build_utils/androidTasks.nim"

when fileExists("src/siwin/build_utils/macosTasks.nim"):
  include "src/siwin/build_utils/macosTasks.nim"


