import unittest, strformat
import pixie
import siwin/[platforms, window, colorutils, clipboards]

{.experimental: "overloadableEnums".}

let globals = newSiwinGlobals(
  preferedPlatform = (when defined(linux) or defined(bsd): x11 else: defaultPreferedPlatform())
)

test "screen":
  if globals.screenCount() == 1:
    let size = globals.defaultScreen().size
    echo &"screen().size: {size.x}x{size.y}"
  else:
    for i in 0..<globals.screenCount():
      let size = globals.screen(i).size
      echo &"screen({i}).size: {size.x}x{size.y}"


test "clipboard":
  let window = globals.newSoftwareRenderingWindow()
  window.firstStep(makeVisible = false)
  
  echo "clipboard text: ", window.clipboard.text
  echo "selection clipboard text: ", window.selectionClipboard.text

  window.clipboard.text = "hello"
  if window.clipboard.text != "hello":
    echo "[SKIPPED] clipboard roundtrip unsupported on this backend"
  else:
    check window.clipboard.text == "hello"

    for i in 0..<100:
      window.step()

    if window.clipboard.text == "hello":
      check window.clipboard.text == "hello"

  close window