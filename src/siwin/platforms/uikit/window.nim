## Single-scene UIKit backend. UIKit owns the view and its backing layer.
import std/[importutils, math, monotimes]
import pkg/vmath
import ../any/[clipboards, window]
import ./[bindings, clipboard, input, opengles, stepping]
from pkg/darwin/quartz_core/calayer import CALayer

privateAccess Window

type
  UIKitSceneEvent* {.pure.} = enum
    ## A temporary interruption can resign active without entering the background.
    willEnterForeground
    didBecomeActive
    willResignActive
    didEnterBackground

  WindowUIKit* = ref object of Window
    view: UIView
    layer: CALayer
    gl: EaglSurface
    scale: float32
    input: UIKitInput
    when defined(siwinUIKitStep):
      inStep: bool

  ScreenUIKit = ref object of Screen

var
  sceneEvent: proc(event: UIKitSceneEvent)
  active: WindowUIKit
  sceneWindow: UIWindow
  displayLink: CADisplayLink
  metalViewClass, glViewClass, controllerClass, sceneDelegateClass, appDelegateClass:
    ObjcClass
  sceneSize: IVec2
  sceneScale: float32

proc setTextInput(view: UIView, enabled: bool): bool =
  if view.isFirstResponder == enabled:
    return true
  if enabled:
    result = view.becomeFirstResponder()
  else:
    result = sceneWindow.rootViewController.becomeFirstResponder()

proc setTextInputActive*(window: Window, enabled: bool): bool {.discardable.} =
  ## Activate or dismiss the system keyboard for committed text input.
  ## Hardware key events are delivered independently of text focus.
  if window == nil or window != active or window.closed:
    return false
  var success: bool
  withUIKit:
    success = active.view.setTextInput(enabled)
  result = success

proc screenUIKit*(number: int32): Screen =
  if number != 0:
    raise newException(ValueError, "Only the main UIKit scene is supported")
  ScreenUIKit()

method width(screen: ScreenUIKit): int32 =
  sceneSize.x

method height(screen: ScreenUIKit): int32 =
  sceneSize.y

proc installView(viewClass: ObjcClass, transparent: bool): UIView =
  let controller = sceneWindow.rootViewController
  result = cast[UIView](viewClass.alloc()).initWithFrame(sceneWindow.bounds)
  result.setMultipleTouchEnabled(true)
  result.setOpaque(not transparent)
  controller.setView(result)
  result.release() # The controller retains its view.
  sceneWindow.makeKeyAndVisible()
  discard controller.becomeFirstResponder()
  result.setNeedsLayout()
  result.layoutIfNeeded()

proc newWindow(screen: int32, transparent, opengl: bool): WindowUIKit =
  if active != nil or screen notin [-1'i32, 0'i32]:
    raise newException(ValueError, "Only one UIKit window is supported")
  if sceneWindow == nil:
    when defined(siwinUIKitStep):
      # A fallback renderer can reuse the scene after a failed first attempt.
      yieldToUIKit()
    else:
      raise newException(
        ValueError,
        "Create a window inside runUIKitApp or build with --noMain -d:siwinUIKitStep",
      )
  var view: UIView
  var layer: CALayer
  withUIKit:
    view = installView(if opengl: glViewClass else: metalViewClass, transparent)
    layer = view.layer
  let clipboard = ClipboardUIKit()
  clipboard.refresh()
  result = WindowUIKit(view: view, layer: layer, scale: sceneScale)
  if opengl:
    result.gl.initContext()
    result.gl.resize(layer, sceneSize.x, sceneSize.y)
  result.m_clipboard = clipboard
  result.m_selectionClipboard = clipboard
  result.m_dragndropClipboard = Clipboard()
  result.m_size = sceneSize
  result.m_transparent = transparent
  result.m_fullscreen = true
  result.m_frameless = true
  result.m_visible = true
  result.redraw()
  active = result

proc newMetalWindowUIKit*(screen: int32, transparent: bool): Window =
  newWindow(screen, transparent, opengl = false)

proc newOpenglWindowUIKit*(screen: int32, transparent: bool): Window =
  newWindow(screen, transparent, opengl = true)

proc newOpenglContextUIKit*(): Window =
  let window = WindowUIKit()
  window.gl.initContext()
  result = window

proc nativeMetalLayer*(window: WindowUIKit): pointer =
  ## Borrowed until close. OpenGL ES windows have no Metal layer.
  if not window.gl.initialized:
    result = window.layer

method makeCurrent(window: WindowUIKit) =
  if window.gl.initialized:
    window.gl.makeCurrent()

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
  if window.view != nil:
    withUIKit:
      displayLink.setPaused(true)
      discard window.view.setTextInput(false)
  if window.eventsHandler.onClose != nil:
    window.eventsHandler.onClose(CloseEvent(window: window))
  if window.gl.initialized:
    window.gl = EaglSurface()
  window.layer = nil
  window.view = nil

method firstStep(window: WindowUIKit, makeVisible = true) =
  if window.closed:
    return
  window.lastTickTime = getMonoTime()
  window.redraw()
  if window.eventsHandler.onResize != nil:
    window.eventsHandler.onResize(
      ResizeEvent(window: window, size: window.size, initial: true)
    )

method serviceWindow(window: WindowUIKit) =
  if window.closed or not window.focused:
    return
  let now = getMonoTime()
  let delta = now - window.lastTickTime
  window.lastTickTime = now
  if window.eventsHandler.onTick != nil:
    window.eventsHandler.onTick(TickEvent(window: window, deltaTime: delta))
  if window.opened and window.redrawRequested and window.eventsHandler.onRender != nil:
    window.redrawRequested = false
    window.makeCurrent()
    window.eventsHandler.onRender(window.newRenderEvent())
    window.sealRenderFrame()

  if window.opened and window.eventsHandler.onRender != nil and window.takeReadyRenderFrame():
    if window.gl.initialized and not window.gl.present():
      window.redraw()

method step(window: WindowUIKit) =
  if window.closed or window != active:
    return
  when defined(siwinUIKitStep):
    if window.inStep:
      raise
        newException(ValueError, "Cannot call step() recursively from a UIKit callback")
    window.inStep = true
    defer:
      window.inStep = false
    yieldToUIKit(window)
    window.serviceWindow()
  else:
    raise newException(
      ValueError,
      "Use --noMain -d:siwinUIKitStep for step() or run(), or return from the UIKit callback",
    )

proc resize(size: IVec2, scale: float32) =
  sceneSize = size
  sceneScale = scale
  # UIKit can lay out an inactive scene. Defer resizing (and any GL work)
  # until the app regains focus.
  if active == nil or active.closed or not active.focused or
      (active.m_size == size and active.scale == scale):
    return
  active.m_size = size
  active.scale = scale
  if active.gl.initialized:
    active.gl.resize(active.layer, size.x, size.y)
  active.redraw()
  if active.eventsHandler.onResize != nil:
    active.eventsHandler.onResize(ResizeEvent(window: active, size: size))

proc layoutSubviews(view: UIView, cmd: SEL) {.cdecl.} =
  callSuper(void, view, cmd)
  # A CAMetalLayer-backed view can start at 1x even on a Retina display.
  var scale = view.traitCollection.displayScale
  if scale <= 0:
    scale = view.contentScaleFactor
  if view.contentScaleFactor != scale:
    view.setContentScaleFactor(scale)
  let
    size = view.bounds.size
    width = round(size.width * scale).int32
    height = round(size.height * scale).int32
  if width <= 0 or height <= 0 or scale <= 0:
    return
  withApplication:
    resize(ivec2(width, height), scale.float32)

proc changeFocus(focused: bool) =
  if active.focused == focused:
    return
  active.m_focused = focused
  if active.focused:
    resize(sceneSize, sceneScale)
    if active.closed:
      return
    ClipboardUIKit(active.clipboard).refresh()
    active.lastTickTime = getMonoTime()
    active.redraw()
  else:
    if active.gl.initialized:
      active.gl.finish()
    active.input.cancelTouches(active)
    active.releaseKeys()
  if active.opened and active.eventsHandler.onStateBoolChanged != nil:
    active.eventsHandler.onStateBoolChanged(
      StateBoolChangedEvent(
        window: active,
        kind: StateBoolChangedEventKind.focus,
        value: active.focused,
        isExternal: true,
      )
    )

proc handleSceneEvent(event: UIKitSceneEvent) =
  if active == nil or active.closed:
    return
  case event
  of UIKitSceneEvent.didBecomeActive:
    changeFocus(true)
  of UIKitSceneEvent.willResignActive:
    changeFocus(false)
  of UIKitSceneEvent.willEnterForeground, UIKitSceneEvent.didEnterBackground:
    discard
  if active.opened and sceneEvent != nil:
    sceneEvent(event)

proc receivingInput(): bool =
  active != nil and active.opened and active.focused

proc sendTouches(view: UIView, touches: NSSet[UITouch], phase: TouchPhase) =
  for touch in touches:
    if not receivingInput():
      break
    let pos = touch.locationInView(view)
    withApplication:
      active.input.handleTouch(
        active, cast[uint](touch), phase, vec2(pos.x, pos.y) * active.scale
      )

proc sendKeys(
    controller: UIViewController,
    presses: NSSet[UIPress],
    event: UIEvent,
    pressed, cancelled: bool,
) =
  let editing = controller.view.isFirstResponder
  let flags = if event == nil: -1 else: event.modifierFlags.int
  for press in presses:
    if not receivingInput():
      break
    let key = press.key
    if key != nil:
      let usage = key.keyCode
      let modifiers = key.modifierFlags.int
      withApplication:
        active.handleHardwareKey(usage, modifiers, pressed, cancelled, editing, flags)

proc metalLayerClass(self: ObjcClass, cmd: SEL): ObjcClass {.cdecl.} =
  objcClass("CAMetalLayer")

proc glLayerClass(self: ObjcClass, cmd: SEL): ObjcClass {.cdecl.} =
  objcClass("CAEAGLLayer")

proc canBecomeFirstResponder(self: NSObject, cmd: SEL): bool {.cdecl.} =
  true

proc hasText(view: UIView, cmd: SEL): bool {.cdecl.} =
  if active == nil or active.closed:
    return false
  if active.eventsHandler.onTextInputState != nil:
    var hasContent = true
    withApplication:
      let state = active.eventsHandler.onTextInputState(AnyWindowEvent(window: active))
      if state.valid:
        hasContent = state.text.len > 0
    return hasContent
  result = true

proc registerView(name: string, cls: var ObjcClass, layerClass: IMP) =
  addClass name, "UIView", cls:
    addProtocol "UIKeyInput"
    # layerClass is a class method, so install it on the metaclass.
    discard getClass(cls).addMethod(selector("layerClass"), layerClass, "#@:")
    addMethod "layoutSubviews", layoutSubviews
    addMethod "canBecomeFirstResponder", canBecomeFirstResponder
    addMethod "hasText", hasText
    addMethod "insertText:",
      proc(view: UIView, cmd: SEL, text: NSString) {.cdecl.} =
        if receivingInput():
          withApplication:
            active.commitText($text)
    addMethod "deleteBackward",
      proc(view: UIView, cmd: SEL) {.cdecl.} =
        if receivingInput():
          withApplication:
            active.commitText("\b")
    addMethod "autocorrectionType",
      proc(view: UIView, cmd: SEL): NSInteger {.cdecl.} =
        1 # UITextAutocorrectionTypeNo
    addMethod "autocapitalizationType",
      proc(view: UIView, cmd: SEL): NSInteger {.cdecl.} =
        0 # UITextAutocapitalizationTypeNone

    template touchMethod(name: string, phase: TouchPhase) =
      addMethod name,
        proc(
            view: UIView, cmd: SEL, touches: NSSet[UITouch], event: UIEvent
        ) {.cdecl.} =
          view.sendTouches(touches, phase)

    touchMethod "touchesBegan:withEvent:", began
    touchMethod "touchesMoved:withEvent:", moved
    touchMethod "touchesEnded:withEvent:", ended
    touchMethod "touchesCancelled:withEvent:", cancelled

proc registerViews() =
  registerView("SiwinMetalView", metalViewClass, cast[IMP](metalLayerClass))
  registerView("SiwinOpenGLView", glViewClass, cast[IMP](glLayerClass))
  addClass "SiwinViewController", "UIViewController", controllerClass:
    addMethod "canBecomeFirstResponder", canBecomeFirstResponder

    template pressMethod(name: string, pressed, cancelled: bool) =
      addMethod name,
        proc(
            controller: UIViewController,
            cmd: SEL,
            presses: NSSet[UIPress],
            event: UIEvent,
        ) {.cdecl.} =
          controller.sendKeys(presses, event, pressed, cancelled)
          callSuper(void, controller, cmd, presses, event)

    pressMethod "pressesBegan:withEvent:", true, false
    pressMethod "pressesEnded:withEvent:", false, false
    pressMethod "pressesCancelled:withEvent:", false, true

when not defined(siwinUIKitStep):
  var setup: proc()

proc connect(
    delegate: NSObject,
    cmd: SEL,
    scene: UIWindowScene,
    session: UISceneSession,
    options: NSObject,
) {.cdecl.} =
  sceneWindow = UIWindow.alloc().initWithScene(scene)
  let controller = cast[UIViewController](controllerClass.new())
  sceneWindow.setRootViewController(controller)
  controller.release()
  when defined(siwinUIKitStep):
    resumeApplication()
  else:
    setup()
    if active == nil:
      raise newException(ValueError, "runUIKitApp callback did not create a window")
    active.firstStep()

  displayLink = CADisplayLink.displayLink(delegate, selector("frame:")).retain()
  displayLink.setPaused(true)
  displayLink.addToRunLoop(NSRunLoop.current(), NSRunLoopCommonModes)

proc disconnect(delegate: NSObject, cmd: SEL, scene: UIWindowScene) {.cdecl.} =
  displayLink.invalidate()
  displayLink.release()
  displayLink = nil
  if active != nil:
    withApplication:
      active.close()
      active = nil
  sceneWindow.release()
  sceneWindow = nil
  sceneSize = ivec2(0, 0)

proc registerDelegates() =
  addClass "SiwinSceneDelegate", "UIResponder", sceneDelegateClass:
    addProtocol "UIWindowSceneDelegate"
    addMethod "window",
      proc(self: NSObject, cmd: SEL): UIWindow {.cdecl.} =
        sceneWindow
    addMethod "scene:willConnectToSession:options:", connect
    addMethod "sceneDidDisconnect:", disconnect
    addMethod "frame:",
      proc(self: NSObject, cmd: SEL, link: CADisplayLink) {.cdecl.} =
        if active != nil:
          when defined(siwinUIKitStep):
            resumeApplication()
          else:
            active.serviceWindow()
    addMethod "sceneWillEnterForeground:",
      proc(self: NSObject, cmd: SEL, scene: UIWindowScene) {.cdecl.} =
        withApplication:
          handleSceneEvent(UIKitSceneEvent.willEnterForeground)
    addMethod "sceneDidBecomeActive:",
      proc(self: NSObject, cmd: SEL, scene: UIWindowScene) {.cdecl.} =
        withApplication:
          handleSceneEvent(UIKitSceneEvent.didBecomeActive)
        displayLink.setPaused(active == nil or active.closed)
    addMethod "sceneWillResignActive:",
      proc(self: NSObject, cmd: SEL, scene: UIWindowScene) {.cdecl.} =
        displayLink.setPaused(true)
        withApplication:
          handleSceneEvent(UIKitSceneEvent.willResignActive)
    addMethod "sceneDidEnterBackground:",
      proc(self: NSObject, cmd: SEL, scene: UIWindowScene) {.cdecl.} =
        withApplication:
          handleSceneEvent(UIKitSceneEvent.didEnterBackground)

  addClass "SiwinAppDelegate", "UIResponder", appDelegateClass:
    addProtocol "UIApplicationDelegate"
    addMethod "application:configurationForConnectingSceneSession:options:",
      proc(
          self: NSObject,
          cmd: SEL,
          app: NSObject,
          session: UISceneSession,
          options: NSObject,
      ): UISceneConfiguration {.cdecl.} =
        result = UISceneConfiguration.configuration(nil, session.role)
        result.setDelegateClass(sceneDelegateClass)

proc runApplication(argc: cint, argv: cstringArray): cint =
  let pool = NSAutoreleasePool.alloc().init()
  defer:
    pool.drain()
  registerViews()
  registerDelegates()
  result = UIApplicationMain(argc, argv, nil, "SiwinAppDelegate")

when defined(siwinUIKitStep):
  proc main(argc: cint, argv: cstringArray): cint {.exportc, cdecl.} =
    startProgram(argc, argv)
    setupForeignThreadGc()
    defer:
      tearDownForeignThreadGc()
    result = runApplication(argc, argv)

else:
  var
    cmdCount {.importc.}: cint
    cmdLine {.importc.}: cstringArray

  proc runUIKitApp*(
      onConnect: proc(), onSceneEvent: proc(event: UIKitSceneEvent) = nil
  ) =
    ## Enter UIApplicationMain on the main thread. Each time the scene connects,
    ## create one window and install its callbacks in onConnect, then return.
    ## onSceneEvent runs on the main thread, including while frame delivery
    ## is paused. Save state in didEnterBackground before iOS can suspend the app.
    if setup != nil or onConnect == nil:
      raise newException(ValueError, "runUIKitApp requires one setup callback")
    setup = onConnect
    sceneEvent = onSceneEvent
    discard runApplication(cmdCount, cmdLine)
