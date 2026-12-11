import std/assertions

when defined(macosx):
  import std/isolation
  import pkg/vmath
  import pkg/darwin/app_kit/nsview
  import pkg/darwin/objc/runtime

  import siwin
  import siwin/platforms/cocoa/window

  proc nativePreservesContentDuringLiveResize(
    view: NSView
  ): bool {.objc: "preservesContentDuringLiveResize".}

  var resizePresentations: int

  proc recordResizePresentation() =
    inc resizePresentations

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

    var renders, resizeRenders: int
    testWindow.eventsHandler.onRender = proc(e: RenderEvent) =
      inc renders
      if e.window.renderingResize:
        inc resizeRenders
        let completion = e.deferResizeCompletion()
        doAssert completion.complete(isolate(ResizePresentation(recordResizePresentation)))

    doAssert not testWindow.rendersResizeSynchronously
    testWindow.rendersResizeSynchronously = true
    doAssert testWindow.rendersResizeSynchronously

    testWindow.size = ivec2(360, 270)
    doAssert resizeRenders == 1, "the resize renders before `size=` returns"
    doAssert resizePresentations == 1, "presentation runs before `size=` returns"
    doAssert not testWindow.renderingResize
    testWindow.serviceWindow()
    doAssert renders == 1, "the resize leaves no redraw queued"

    testWindow.rendersResizeSynchronously = false
    testWindow.size = ivec2(320, 240)
    doAssert renders == 1, "without the option, resizes render on the next pass"
    testWindow.serviceWindow()
    doAssert renders == 2 and resizeRenders == 1
