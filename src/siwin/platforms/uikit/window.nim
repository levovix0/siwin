## Single-scene UIKit backend. UIKit owns the view and its CAMetalLayer.
import std/[importutils, monotimes]
import pkg/vmath
import ../any/window
import ./input

{.compile("siwin_uikit.m", "-fobjc-arc").}
{.
  passL: "-framework UIKit -framework QuartzCore -framework Metal -framework Foundation"
.}
{.passL: "-lobjc".}

privateAccess Window

type
  UIKitSceneEvent* {.pure.} = enum
    ## A temporary interruption can resign active without entering the background.
    willEnterForeground
    didBecomeActive
    willResignActive
    didEnterBackground

  WindowUIKit* = ref object of Window
    view, layer: pointer
    scale: float32
    input: UIKitInput

  ScreenUIKit = ref object of Screen

var
  cmdCount {.importc.}: cint
  cmdLine {.importc.}: cstringArray
  setup: proc()
  sceneEvent: proc(event: UIKitSceneEvent)
  active: WindowUIKit
  sceneView, sceneLayer: pointer
  sceneSize: IVec2
  sceneScale: float32

proc siwinUIKitMain(argc: cint, argv: cstringArray): cint {.importc, cdecl.}

proc siwinUIKitSetTextInput(view: pointer, enabled: cint): cint {.importc, cdecl.}

proc setTextInputActive*(window: Window, enabled: bool): bool {.discardable.} =
  ## Activate or dismiss the system keyboard for committed text input.
  ## Hardware key events are delivered independently of text focus.
  if window == nil or window != active or window.closed:
    return false
  siwinUIKitSetTextInput(active.view, cint(enabled)).bool

proc runUIKitApp*(onConnect: proc(), onSceneEvent: proc(event: UIKitSceneEvent) = nil) =
  ## Enter UIApplicationMain on the main thread. Each time the scene connects,
  ## create one Metal window and install its callbacks in onConnect, then return.
  ## onSceneEvent runs on the main thread, including while frame delivery
  ## is paused. Save state in didEnterBackground before iOS can suspend the app.
  if setup != nil or onConnect == nil:
    raise newException(ValueError, "runUIKitApp requires one setup callback")
  setup = onConnect
  sceneEvent = onSceneEvent
  discard siwinUIKitMain(cmdCount, cmdLine)

proc screenUIKit*(number: int32): Screen =
  if number != 0:
    raise newException(ValueError, "Only the main UIKit scene is supported")
  ScreenUIKit()

method width(screen: ScreenUIKit): int32 =
  sceneSize.x

method height(screen: ScreenUIKit): int32 =
  sceneSize.y

proc newMetalWindowUIKit*(screen: int32, transparent: bool): Window =
  if sceneLayer == nil or active != nil or screen notin [-1'i32, 0'i32]:
    raise newException(ValueError, "Create one Metal window inside runUIKitApp")
  active = WindowUIKit(view: sceneView, layer: sceneLayer, scale: sceneScale)
  active.m_size = sceneSize
  active.m_transparent = transparent
  active.m_fullscreen = true
  active.m_frameless = true
  active.m_visible = true
  active.redraw()
  active

proc nativeMetalLayer*(window: WindowUIKit): pointer =
  ## Borrowed until the scene disconnects.
  window.layer

method uiScale(window: WindowUIKit): float32 =
  window.scale

method `separateTouch=`(window: WindowUIKit, value: bool) =
  window.m_separateTouch = value

method close(window: WindowUIKit) =
  if window.closed:
    return
  window.m_closed = true
  window.m_visible = false
  window.m_focused = false
  window.input.cancelTouches(window)
  window.releaseKeys()
  discard siwinUIKitSetTextInput(window.view, 0)
  if window.eventsHandler.onClose != nil:
    window.eventsHandler.onClose(CloseEvent(window: window))
  window.layer = nil
  window.view = nil

method step(window: WindowUIKit) =
  raise newException(
    EventLoopUnsupportedDefect,
    "UIKit owns the event loop. Return from the runUIKitApp callback.",
  )

method serviceWindow(window: WindowUIKit) =
  if window.closed or not window.focused:
    return
  let now = getMonoTime()
  let delta = now - window.lastTickTime
  window.lastTickTime = now
  if window.eventsHandler.onTick != nil:
    window.eventsHandler.onTick(TickEvent(window: window, deltaTime: delta))
  if window.opened and window.redrawRequested:
    window.redrawRequested = false
    if window.eventsHandler.onRender != nil:
      window.eventsHandler.onRender(RenderEvent(window: window))

proc siwinUIKitSize(width, height: cint, scale: cfloat) {.cdecl, exportc.} =
  if width <= 0 or height <= 0 or scale <= 0:
    return
  sceneSize = ivec2(width, height)
  sceneScale = scale
  if active == nil or active.closed or
      (active.m_size == sceneSize and active.scale == scale):
    return
  active.m_size = sceneSize
  active.scale = scale
  active.redraw()
  if active.eventsHandler.onResize != nil:
    active.eventsHandler.onResize(ResizeEvent(window: active, size: sceneSize))

proc siwinUIKitConnect(view, layer: pointer): cint {.cdecl, exportc.} =
  sceneView = view
  sceneLayer = layer
  setup()
  if active == nil:
    raise newException(ValueError, "runUIKitApp callback did not create a Metal window")
  if active.eventsHandler.onResize != nil:
    active.eventsHandler.onResize(
      ResizeEvent(window: active, size: sceneSize, initial: true)
    )
  cint(active.transparent)

proc changeFocus(focused: bool) =
  if active.focused == focused:
    return
  active.m_focused = focused
  if active.focused:
    active.lastTickTime = getMonoTime()
    active.redraw()
  else:
    active.input.cancelTouches(active)
    active.releaseKeys()
  if active.eventsHandler.onStateBoolChanged != nil:
    active.eventsHandler.onStateBoolChanged(
      StateBoolChangedEvent(
        window: active,
        kind: StateBoolChangedEventKind.focus,
        value: active.focused,
        isExternal: true,
      )
    )

proc siwinUIKitSceneEvent(value: cint) {.cdecl, exportc.} =
  if active == nil or active.closed:
    return
  let event = UIKitSceneEvent(value)
  case event
  of UIKitSceneEvent.didBecomeActive:
    changeFocus(true)
  of UIKitSceneEvent.willResignActive:
    changeFocus(false)
  of UIKitSceneEvent.willEnterForeground, UIKitSceneEvent.didEnterBackground:
    discard
  if sceneEvent != nil:
    sceneEvent(event)

proc siwinUIKitFrame() {.cdecl, exportc.} =
  if active != nil:
    active.serviceWindow()

proc siwinUIKitTouch(key: uint, phase: cint, x, y: cfloat) {.cdecl, exportc.} =
  if active != nil and active.opened and active.focused:
    active.input.handleTouch(active, key, TouchPhase(phase), vec2(x, y) * active.scale)

proc siwinUIKitKey(
    usage, keyFlags, eventFlags, pressed, cancelled, editing: cint
) {.cdecl, exportc.} =
  if active != nil and active.opened and active.focused:
    active.handleHardwareKey(
      usage, keyFlags, pressed.bool, cancelled.bool, editing.bool, eventFlags
    )

proc siwinUIKitText(text: cstring) {.cdecl, exportc.} =
  if active != nil and active.opened and active.focused:
    active.commitText($text)

proc siwinUIKitHasText(): cint {.cdecl, exportc.} =
  if active == nil or active.closed:
    return 0
  if active.eventsHandler.onTextInputState != nil:
    let state = active.eventsHandler.onTextInputState(AnyWindowEvent(window: active))
    if state.valid:
      return cint(state.text.len > 0)
  return 1

proc siwinUIKitDisconnect() {.cdecl, exportc.} =
  if active != nil:
    active.close()
    active = nil
  sceneView = nil
  sceneLayer = nil
  sceneSize = ivec2(0, 0)
