import std/assertions

when defined(macosx):
  import pkg/vmath
  import pkg/darwin/app_kit/nsview
  import pkg/darwin/objc/runtime
  from pkg/darwin/opengl/cgltypes import CGLContextObj

  import siwin
  import siwin/platforms/cocoa/window

  proc nativePreservesContentDuringLiveResize(
    view: NSView
  ): bool {.objc: "preservesContentDuringLiveResize".}

  const openGlFramework = "/System/Library/Frameworks/OpenGL.framework/OpenGL"
  proc CGLGetCurrentContext(): CGLContextObj {.cdecl, importc, dynlib: openGlFramework.}

  var resizePresentations: int

  proc recordResizePresentation(payload: pointer) {.nimcall.} =
    inc resizePresentations

  when compileOption("threads"):
    import std/os

    proc renderOnWorker(frame: Frame) {.thread.} =
      doAssert frame.renderingResize
      sleep(15)
      doAssert frame.finish(newFramePresentation(nil, recordResizePresentation))

  block macosOpenGlLiveResizePreservation:
    let testWindow = newOpenglWindowCocoa(
      size = ivec2(320, 240),
      title = "siwin live resize preservation test",
      vsync = false,
    )
    defer:
      if testWindow.opened:
        testWindow.close()

    let view = cast[NSView](testWindow.nativeViewHandle())

    doAssert not testWindow.preservesContentDuringLiveResize
    doAssert not view.nativePreservesContentDuringLiveResize()

    testWindow.preservesContentDuringLiveResize = true
    doAssert testWindow.preservesContentDuringLiveResize
    doAssert view.nativePreservesContentDuringLiveResize()

    testWindow.preservesContentDuringLiveResize = false
    doAssert not testWindow.preservesContentDuringLiveResize
    doAssert not view.nativePreservesContentDuringLiveResize()

  block macosSynchronousResizeRender:
    let testWindow = newOpenglWindowCocoa(
      size = ivec2(320, 240),
      title = "siwin synchronous resize render test",
      vsync = false,
    )
    defer:
      if testWindow.opened:
        testWindow.close()

    when compileOption("threads"):
      var worker: Thread[Frame]
    var renders, resizeRenders: int
    testWindow.eventsHandler.onRender = proc(e: RenderEvent) =
      inc renders
      if e.window.renderingResize:
        inc resizeRenders
        e.frame.delay()
        when compileOption("threads"):
          createThread(worker, renderOnWorker, e.frame)
        else:
          doAssert e.frame.finish(newFramePresentation(nil, recordResizePresentation))

    doAssert not testWindow.rendersResizeSynchronously
    testWindow.rendersResizeSynchronously = true
    doAssert testWindow.rendersResizeSynchronously

    testWindow.size = ivec2(360, 270)
    doAssert resizeRenders == 1, "the resize renders before `size=` returns"
    doAssert resizePresentations == 1, "presentation runs before `size=` returns"
    when compileOption("threads"):
      joinThread(worker)
    doAssert not testWindow.renderingResize
    testWindow.serviceWindow()
    doAssert renders == 1, "the resize leaves no redraw queued"

    testWindow.rendersResizeSynchronously = false
    testWindow.size = ivec2(320, 240)
    doAssert renders == 1, "without the option, resizes render on the next pass"
    testWindow.serviceWindow()
    doAssert renders == 2 and resizeRenders == 1

  block macosReentrantResizeRender:
    let testWindow = newOpenglWindowCocoa(
      size = ivec2(320, 240),
      title = "siwin reentrant resize render test",
      vsync = false,
    )
    defer:
      if testWindow.opened:
        testWindow.close()

    testWindow.rendersResizeSynchronously = true
    var renders: int
    testWindow.eventsHandler.onRender = proc(e: RenderEvent) =
      inc renders
      case renders
      of 1:
        doAssert not e.window.renderingResize
        testWindow.size = ivec2(360, 270)
        doAssert renders == 1, "resizing during a frame queues the next render"
      of 3:
        doAssert e.window.renderingResize
        e.frame.delay()
        testWindow.redraw()
        testWindow.serviceWindow()
        doAssert renders == 3, "servicing a frame cannot reenter onRender"
        doAssert e.frame.finish(), "the outer frame still owns its completion"
      else:
        doAssert not e.window.renderingResize
    testWindow.redraw()
    testWindow.serviceWindow()
    testWindow.serviceWindow()
    doAssert renders == 2
    testWindow.size = ivec2(320, 240)
    testWindow.serviceWindow()
    doAssert renders == 4

  block macosCloseDuringResize:
    let testWindow = newOpenglWindowCocoa(
      size = ivec2(320, 240), title = "siwin close during resize test", vsync = false
    )
    defer:
      if testWindow.opened:
        testWindow.close()

    testWindow.rendersResizeSynchronously = true
    var renders: int
    testWindow.eventsHandler.onResize = proc(e: ResizeEvent) =
      e.window.close()
    testWindow.eventsHandler.onRender = proc(e: RenderEvent) =
      inc renders
    testWindow.size = ivec2(360, 270)
    doAssert testWindow.closed
    doAssert renders == 0

  block macosResizePreservesOpenGlContext:
    let first = newOpenglWindowCocoa(size = ivec2(320, 240), vsync = false)
    let second = newOpenglWindowCocoa(size = ivec2(320, 240), vsync = false)
    defer:
      second.close()
      first.close()

    second.makeCurrent()
    let secondContext = CGLGetCurrentContext()
    second.rendersResizeSynchronously = true
    var resizeRenders: int
    second.eventsHandler.onRender = proc(e: RenderEvent) =
      doAssert e.window.renderingResize
      doAssert CGLGetCurrentContext() == secondContext
      inc resizeRenders
    first.eventsHandler.onRender = proc(e: RenderEvent) =
      let firstContext = CGLGetCurrentContext()
      doAssert firstContext != secondContext
      second.size = ivec2(360, 270)
      doAssert CGLGetCurrentContext() == firstContext
    first.redraw()
    first.serviceWindow()
    doAssert resizeRenders == 1
