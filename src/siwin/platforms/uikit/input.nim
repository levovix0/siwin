## UIKit gives each contact a stable UITouch address until it ends or is cancelled.
import std/tables
import pkg/vmath
import ../any/window

type
  TouchPhase* = enum
    began
    moved
    ended
    cancelled

  UIKitInput* = object
    contacts: Table[uint, int]
    nextId, mouseId: int
    mouseStart: Vec2

proc handleTouch*(
    input: var UIKitInput, window: Window, key: uint, phase: TouchPhase, pos: Vec2
) =
  let pressed = phase == began
  if pressed:
    if key in input.contacts:
      return
    inc input.nextId
    input.contacts[key] = input.nextId
    if input.contacts.len == 1 and not window.separateTouch:
      input.mouseId = input.nextId
      input.mouseStart = pos
    else:
      window.touchScreen.touches[input.nextId] = Touch(
        id: input.nextId, pressed: true, device: TouchDeviceKind.touchScreen, pos: pos
      )

  let id = input.contacts.getOrDefault(key)
  if id == 0:
    return
  let released = phase in {ended, cancelled}
  if released:
    input.contacts.del(key)
  let events = window.eventsHandler
  if id == input.mouseId:
    let changed = window.mouse.pos != pos
    window.mouse.pos = pos
    # A callback may close the window and cancel every remaining contact.
    if pressed:
      window.mouse.pressed.incl(MouseButton.left)
    elif released:
      window.mouse.pressed.excl(MouseButton.left)
      input.mouseId = 0
    if (changed or pressed) and events.onMouseMove != nil:
      events.onMouseMove(
        MouseMoveEvent(window: window, pos: pos, kind: MouseMoveKind.move)
      )
      if window.closed:
        return
    if (pressed or released) and events.onMouseButton != nil:
      events.onMouseButton(
        MouseButtonEvent(
          window: window,
          button: MouseButton.left,
          pressed: pressed,
          generated: phase == cancelled,
        )
      )
      if window.closed:
        return
    if phase == ended and events.onClick != nil and
        dist(input.mouseStart, pos) <= 5 * window.uiScale():
      events.onClick(ClickEvent(window: window, button: MouseButton.left, pos: pos))
  else:
    let touch = window.touchScreen.touches[id]
    touch.pos = pos
    if released:
      touch.pressed = false
      window.touchScreen.touches.del(id)
    if phase == moved:
      if events.onTouchMove != nil:
        events.onTouchMove(
          TouchMoveEvent(
            window: window, touch: touch, pos: pos, kind: MouseMoveKind.move
          )
        )
    elif events.onTouch != nil:
      events.onTouch(TouchEvent(window: window, touch: touch, pressed: pressed))
  if window.opened:
    window.redraw()

proc cancelTouches*(input: var UIKitInput, window: Window) =
  # UIKit may suspend the scene before delivering touchesCancelled.
  while input.contacts.len > 0:
    var key: uint
    for contact in input.contacts.keys:
      key = contact
      break
    let id = input.contacts[key]
    let pos =
      if id == input.mouseId:
        window.mouse.pos
      else:
        window.touchScreen.touches[id].pos
    input.handleTouch(window, key, cancelled, pos)

func keyForUsage*(usage: int): Key =
  ## UIKey.keyCode uses the USB keyboard usage page (UIKit/UIKeyConstants.h).
  const
    symbols = [
      Key.enter, Key.escape, Key.backspace, Key.tab, Key.space, Key.minus, Key.equal,
      Key.lbracket, Key.rbracket, Key.backslash, Key.unknown, Key.semicolon, Key.quote,
      Key.tilde, Key.comma, Key.dot, Key.slash, Key.capsLock,
    ]
    navigation = [
      Key.printScreen, Key.scrollLock, Key.pause, Key.insert, Key.home, Key.pageUp,
      Key.del, Key.End, Key.pageDown, Key.right, Key.left, Key.down, Key.up,
    ]
    keypad = [
      Key.numLock, Key.divide, Key.multiply, Key.subtract, Key.add, Key.enter,
      Key.npad1, Key.npad2, Key.npad3, Key.npad4, Key.npad5, Key.npad6, Key.npad7,
      Key.npad8, Key.npad9, Key.npad0, Key.npadDot,
    ]
    modifiers = [
      Key.lcontrol, Key.lshift, Key.lalt, Key.lsystem, Key.rcontrol, Key.rshift,
      Key.ralt, Key.rsystem,
    ]
  case usage
  of 0x04 .. 0x1d:
    Key(ord(Key.a) + usage - 0x04)
  of 0x1e .. 0x27:
    Key(ord(Key.n1) + usage - 0x1e)
  of 0x28 .. 0x39:
    symbols[usage - 0x28]
  of 0x3a .. 0x45:
    Key(ord(Key.f1) + usage - 0x3a)
  of 0x46 .. 0x52:
    navigation[usage - 0x46]
  of 0x53 .. 0x63:
    keypad[usage - 0x53]
  of 0x64:
    Key.backslash
  of 0x65:
    Key.menu
  of 0x67:
    Key.equal
  of 0x68 .. 0x6a:
    Key(ord(Key.f13) + usage - 0x68)
  of 0xe0 .. 0xe7:
    modifiers[usage - 0xe0]
  else:
    Key.unknown

func modifiersForFlags*(flags: int): set[ModifierKey] =
  ## UIKeyModifierFlags from UIKit/UICommand.h.
  for bit, modifier in [
    ModifierKey.capsLock, ModifierKey.shift, ModifierKey.control, ModifierKey.alt,
    ModifierKey.system,
  ]:
    if (flags and (1 shl (16 + bit))) != 0:
      result.incl(modifier)

proc handleKey*(window: Window, key: Key, pressed: bool, generated = false) =
  if key == Key.unknown:
    return
  let wasDown = key in window.keyboard.pressed
  if pressed:
    window.keyboard.pressed.incl(key)
  elif wasDown:
    window.keyboard.pressed.excl(key)
  else:
    return
  if window.eventsHandler.onKey != nil:
    window.eventsHandler.onKey(
      KeyEvent(
        window: window,
        key: key,
        pressed: pressed,
        repeated: pressed and wasDown,
        generated: generated,
        modifiers: window.keyboard.modifiers,
      )
    )
  window.redraw()

proc handleHardwareKey*(
    window: Window,
    usage, flags: int,
    pressed, cancelled, editing: bool,
    eventFlags = -1,
) =
  let key = keyForUsage(usage)
  # UIKeyInput sends editing commands asynchronously, sometimes after key-up.
  # Keep them ordered with inserted text and deliver them only once.
  if editing and pressed and key in {Key.enter, Key.backspace}:
    return
  # UIKey keeps the modifier snapshot from key-down, even on release.
  if pressed:
    window.keyboard.modifiers = modifiersForFlags(flags)
  elif eventFlags != -1:
    window.keyboard.modifiers = modifiersForFlags(eventFlags)
  else:
    # UIKit permits a nil event. Keep modifiers pressed since this key went down.
    for (left, right, modifier) in [
      (Key.lshift, Key.rshift, ModifierKey.shift),
      (Key.lcontrol, Key.rcontrol, ModifierKey.control),
      (Key.lalt, Key.ralt, ModifierKey.alt),
      (Key.lsystem, Key.rsystem, ModifierKey.system),
    ]:
      if key in {left, right} and
          ((window.keyboard.pressed - {key}) * {left, right}).len == 0:
        window.keyboard.modifiers.excl(modifier)
  window.handleKey(key, pressed, cancelled)

proc releaseKeys*(window: Window) =
  window.keyboard.modifiers = {}
  for key in window.keyboard.pressed:
    window.handleKey(key, false, generated = true)

proc commitText*(window: Window, text: string) =
  # UIKeyInput sends editing commands without physical key-up events.
  let command =
    case text
    of "\b": Key.backspace
    of "\r", "\n": Key.enter
    of "\t": Key.tab
    else: Key.unknown
  if command != Key.unknown:
    if command notin window.keyboard.pressed:
      window.handleKey(command, true)
      window.handleKey(command, false)
  elif text.len > 0 and window.eventsHandler.onTextInput != nil:
    window.eventsHandler.onTextInput(
      TextInputEvent(
        window: window,
        kind: textInputCommit,
        text: text,
        replacementStart: -1,
        replacementLength: -1,
      )
    )
    window.redraw()
