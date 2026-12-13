import std/[importutils, tables, unittest]
import pkg/vmath
import siwin/platforms/any/window
import siwin/platforms/uikit/input

privateAccess Window

suite "UIKit touch delivery":
  test "a tap moves and presses the primary mouse button":
    let window = Window()
    var
      input: UIKitInput
      clicks: seq[Vec2]
      buttons: seq[bool]
    window.eventsHandler.onMouseButton = proc(e: MouseButtonEvent) =
      check e.button == MouseButton.left
      check (MouseButton.left in e.window.mouse.pressed) == e.pressed
      buttons.add(e.pressed)
    window.eventsHandler.onClick = proc(e: ClickEvent) =
      clicks.add(e.pos)
    input.handleTouch(window, 11, began, vec2(12, 14))
    check window.mouse.pos == vec2(12, 14)
    input.handleTouch(window, 11, ended, vec2(12, 15))
    check buttons == @[true, false]
    check clicks == @[vec2(12, 15)]
    check window.touchScreen.touches.len == 0

  test "closing during the first or last mouse move ends the tap":
    for phase in [began, ended]:
      let window = Window()
      var
        input: UIKitInput
        closeDelivered: bool
      if phase == ended:
        input.handleTouch(window, 1, began, vec2(1, 1))
      window.eventsHandler.onMouseButton = proc(e: MouseButtonEvent) =
        check not closeDelivered
      window.eventsHandler.onClick = proc(e: ClickEvent) =
        fail()
      window.eventsHandler.onMouseMove = proc(e: MouseMoveEvent) =
        check (MouseButton.left in e.window.mouse.pressed) == (phase == began)
        # Match WindowUIKit.close, including cancellation before onClose.
        e.window.close()
        input.cancelTouches(e.window)
        closeDelivered = true
      input.handleTouch(window, 1, phase, vec2(1, 2))
      check closeDelivered
      check window.mouse.pressed == {}

  test "closing during mouse release suppresses the click":
    let window = Window()
    var input: UIKitInput
    window.eventsHandler.onMouseButton = proc(e: MouseButtonEvent) =
      if not e.pressed:
        e.window.close()
    window.eventsHandler.onClick = proc(e: ClickEvent) =
      fail()
    input.handleTouch(window, 1, began, vec2(1, 1))
    input.handleTouch(window, 1, ended, vec2(1, 1))
    check window.closed
    check window.mouse.pressed == {}

  test "separate touches keep independent IDs and positions through movement and release":
    let window = Window()
    window.m_separateTouch = true
    var
      input: UIKitInput
      changes: seq[(int, bool)]
      moves: seq[(int, Vec2)]
    window.eventsHandler.onTouch = proc(e: TouchEvent) =
      changes.add((e.touch.id, e.pressed))
      check e.touch.pressed == e.pressed
    window.eventsHandler.onTouchMove = proc(e: TouchMoveEvent) =
      moves.add((e.touch.id, e.pos))
      check e.touch.pos == e.pos
    input.handleTouch(window, 40, began, vec2(10, 20))
    input.handleTouch(window, 30, began, vec2(30, 40))
    input.handleTouch(window, 30, moved, vec2(50, 60))
    check window.touchScreen.touches[1].pos == vec2(10, 20)
    check window.touchScreen.touches[2].pos == vec2(50, 60)
    check moves == @[(2, vec2(50, 60))]
    input.handleTouch(window, 40, ended, vec2(10, 20))
    input.cancelTouches(window)
    input.handleTouch(window, 30, ended, vec2(50, 60))
    check changes == @[(1, true), (2, true), (1, false), (2, false)]
    check window.touchScreen.touches.len == 0
    check window.mouse.pressed == {}

  test "focus loss releases emulated mouse and extra contacts without a click":
    let window = Window()
    var
      input: UIKitInput
      releases, clicks: int
    window.eventsHandler.onMouseButton = proc(e: MouseButtonEvent) =
      if not e.pressed:
        check e.generated
        inc releases
    window.eventsHandler.onClick = proc(e: ClickEvent) =
      inc clicks
    input.handleTouch(window, 100, began, vec2(0, 0))
    input.handleTouch(window, 200, began, vec2(3, 5))
    check MouseButton.left in window.mouse.pressed
    check window.touchScreen.touches.len == 1
    input.cancelTouches(window)
    input.cancelTouches(window)
    check window.touchScreen.touches.len == 0
    check window.mouse.pressed == {}
    check releases == 1
    check clicks == 0

suite "UIKit keyboard delivery":
  test "HID usages and modifier flags map to Siwin keys":
    check keyForUsage(0x04) == Key.a
    check keyForUsage(0x1d) == Key.z
    check keyForUsage(0x27) == Key.n0
    check keyForUsage(0x28) == Key.enter
    check keyForUsage(0x2a) == Key.backspace
    check keyForUsage(0x4c) == Key.del
    check keyForUsage(0x52) == Key.up
    check keyForUsage(0x58) == Key.enter
    check keyForUsage(0xe7) == Key.rsystem
    check keyForUsage(0xffff) == Key.unknown
    check modifiersForFlags(0x120000) == {ModifierKey.shift, ModifierKey.system}

  test "text commits are independent from physical presses":
    let window = Window()
    var
      commits: seq[string]
      keys: seq[(Key, bool, bool)]
    window.eventsHandler.onTextInput = proc(e: TextInputEvent) =
      check e.kind == textInputCommit
      commits.add(e.text)
    window.eventsHandler.onKey = proc(e: KeyEvent) =
      keys.add((e.key, e.pressed, e.repeated))
    window.commitText("Café")
    window.commitText("日本")
    check commits == @["Café", "日本"]
    check keys.len == 0
    window.handleKey(Key.backspace, true)
    window.commitText("\b")
    window.handleKey(Key.backspace, true)
    window.handleKey(Key.backspace, false)
    window.commitText("\n")
    check keys ==
      @[
        (Key.backspace, true, false),
        (Key.backspace, true, true),
        (Key.backspace, false, false),
        (Key.enter, true, false),
        (Key.enter, false, false),
      ]
    check window.keyboard.pressed == {}
    check commits.len == 2

  test "editing commands can arrive from UIKit after hardware key-up":
    let window = Window()
    var edits: seq[Key]
    window.eventsHandler.onKey = proc(e: KeyEvent) =
      if e.pressed:
        edits.add(e.key)
    for code in [0x2a, 0x28]:
      window.handleHardwareKey(code, 0, true, false, true)
      window.handleHardwareKey(code, 0, false, false, true)
    check edits.len == 0
    window.commitText("\b")
    window.commitText("\n")
    check edits == @[Key.backspace, Key.enter]
    window.handleHardwareKey(0xe1, 0x20000, true, false, false)
    check window.keyboard.modifiers == {ModifierKey.shift}
    window.handleHardwareKey(0xe1, 0x20000, false, false, false)
    check window.keyboard.modifiers == {}

  test "releasing a key reports the modifiers held at release":
    let window = Window()
    var releases: seq[set[ModifierKey]]
    window.eventsHandler.onKey = proc(e: KeyEvent) =
      if not e.pressed:
        releases.add(e.modifiers)
    window.handleHardwareKey(0x04, 0, true, false, false) # A
    window.handleHardwareKey(0xe1, 0x20000, true, false, false) # Shift
    window.handleHardwareKey(0x04, 0, false, false, false, eventFlags = 0x20000)
    check window.keyboard.modifiers == {ModifierKey.shift}
    window.handleHardwareKey(0xe1, 0x20000, false, false, false, eventFlags = 0)
    # UIKit may report a held modifier without an individual press for it.
    window.handleHardwareKey(0x04, 0, true, false, false)
    window.handleHardwareKey(0x04, 0, false, false, false, eventFlags = 0x100000)
    check releases == @[{ModifierKey.shift}, {}, {ModifierKey.system}]

  test "releasing a key without a presses event preserves later modifiers":
    let window = Window()
    window.handleHardwareKey(0x04, 0, true, false, false)
    window.handleHardwareKey(0xe1, 0x20000, true, false, false)
    window.handleHardwareKey(0x04, 0, false, false, false)
    check window.keyboard.modifiers == {ModifierKey.shift}
    window.handleHardwareKey(0xe1, 0x20000, false, false, false)
    check window.keyboard.modifiers == {}

  test "leaving the scene clears modifiers and releases held keys once":
    let window = Window()
    var released: set[Key]
    window.eventsHandler.onKey = proc(e: KeyEvent) =
      if not e.pressed:
        check e.generated
        check e.modifiers == {}
        check e.key notin released
        released.incl(e.key)
    window.keyboard.modifiers = {ModifierKey.shift}
    window.handleKey(Key.lshift, true)
    window.handleKey(Key.a, true)
    window.releaseKeys()
    window.handleKey(Key.a, false)
    check released == {Key.lshift, Key.a}
    check window.keyboard.pressed == {}
