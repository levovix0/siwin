## Run in a disposable Simulator with tests/ios/Info.plist. This writes to its clipboard.
## Build normally for the Metal callback test, or use --noMain -d:siwinUIKitStep
## for the portable OpenGL ES loop.
when defined(ios):
  import std/assertions
  from std/posix import pthread_self, pthread_equal
  import siwin, vmath

  static:
    doAssert not declared(runUIKitApp)
    doAssert not declared(UIKitSceneEvent)
    doAssert not declared(WindowUIKit)

  let appThread = pthread_self()
  var initial, ticks, renders, closes: int

  proc installHandlers(window: Window) =
    doAssert window.size.x > 0 and window.size.y > 0
    doAssert window.uiScale >= 1
    window.eventsHandler.onResize = proc(e: ResizeEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      doAssert e.size == e.window.size
      if e.initial:
        inc initial
    window.eventsHandler.onTick = proc(e: TickEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      inc ticks
      if ticks == 1:
        let clipboard = e.window.clipboard
        clipboard.text = "café 日本"
        doAssert clipboard["text/plain"] == "café 日本"
        clipboard["text/plain"] = "π"
        doAssert e.window.selectionClipboard.text == "π"
        doAssert clipboard.files.len == 0
        doAssert clipboard["image/png"].len == 0
      if ticks == 3:
        e.window.redraw()
    window.eventsHandler.onClose = proc(e: CloseEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      inc closes

  proc verify(window: Window) =
    window.close()
    doAssert window.closed
    doAssert initial == 1 and closes == 1
    doAssert renders == 2 and ticks >= 3
    echo "UIKit window passed"

  when defined(siwinUIKitStep):
    import opengl

    let globals = newSiwinGlobals()
    let window = globals.newOpenglWindow()
    window.installHandlers()
    let offscreen = globals.newOpenglContext()
    doAssert glGetString(GL_VERSION) != nil
    offscreen.close()
    window.makeCurrent()
    var focused = false
    window.eventsHandler.onStateBoolChanged = proc(e: StateBoolChangedEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      if e.kind == StateBoolChangedEventKind.focus and e.value:
        focused = true
        doAssertRaises ValueError:
          e.window.step()
    window.eventsHandler.onRender = proc(e: RenderEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      inc renders
      doAssert glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE
      glClearColor(0.75, 0.25, 0.5, 1)
      glClear(GL_COLOR_BUFFER_BIT or GL_DEPTH_BUFFER_BIT)
      var pixel: array[4, uint8]
      glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, addr pixel[0])
      doAssert pixel[0] in 190'u8 .. 192'u8 and pixel[1] in 63'u8 .. 65'u8
      if renders == 2:
        e.window.close()
    window.firstStep()
    while window.opened:
      window.step()
    doAssert focused
    window.verify()
  else:
    import siwin/platforms/uikit

    var activated = false
    proc connect() =
      let window = newMetalWindow()
      window.installHandlers()
      window.eventsHandler.onRender = proc(e: RenderEvent) =
        doAssert pthread_equal(pthread_self(), appThread) != 0 and activated
        doAssert WindowUIKit(e.window).nativeMetalLayer() != nil
        inc renders
        if renders == 2:
          doAssert e.window.setTextInputActive(true)
          doAssert e.window.setTextInputActive(false)
          e.window.close()
          doAssert WindowUIKit(e.window).nativeMetalLayer() == nil
          e.window.verify()
          quit(0)

    proc sceneChanged(event: UIKitSceneEvent) =
      doAssert pthread_equal(pthread_self(), appThread) != 0
      if event == UIKitSceneEvent.didBecomeActive:
        activated = true

    runUIKitApp(connect, sceneChanged)
