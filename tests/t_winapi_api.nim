when defined(windows):
  import std/[dynlib, unittest]

  import vmath
  import siwin/platforms/any/window as anyWindow
  import siwin/platforms/winapi/window
  import siwin/platforms/winapi/windowOpengl
  import siwin/platforms/winapi/windowVulkan
  import siwin/platforms/winapi/winapi

  suite "optional Vulkan loader":
    test "Vulkan loads only when a Vulkan window needs it":
      # Referencing the constructor must not load Vulkan at startup.
      let createWindow = newVulkanWindowWinapi
      check createWindow != nil
      check GetModuleHandle("vulkan-1.dll") == 0

      let loader = loadLib("vulkan-1.dll")
      if loader == nil:
        expect OSError:
          discard newVulkanWindowWinapi(nil)
      else:
        loader.unloadLib()

  suite "Win32 native window access":
    test "software windows expose native handles":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(64, 64))
      defer:
        window.close()
      let handle: HWnd = window.handle
      let instance: HInstance = hInstance
      check handle != 0
      check IsWindow(handle) != 0
      check instance != 0
      check instance == GetModuleHandle(nil)

    test "software present can be disabled for external presenters":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(64, 64))
      defer:
        window.close()
      check window.softwarePresentEnabled
      window.setSoftwarePresentEnabled(false)
      check not window.softwarePresentEnabled

    test "OpenGL fallback uses the existing software window":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(64, 64))
      defer:
        window.close()
      let handle = window.handle
      block:
        let fallback = newWinapiOpenGlFallback(window)
        fallback.makeCurrent()
        let firstContext = wglGetCurrentContext()
        check firstContext != 0
        check window.handle == handle
        fallback.swapBuffers()
        block:
          let second = newWinapiOpenGlFallback(window)
          second.makeCurrent()
          check wglGetCurrentContext() != firstContext
          fallback.makeCurrent()
          check wglGetCurrentContext() == firstContext
      when defined(gcDestructors):
        check wglGetCurrentContext() == 0

    test "missing fallback windows fail safely":
      expect ValueError:
        discard newWinapiOpenGlFallback(nil)
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(64, 64))
      window.close()
      expect ValueError:
        discard newWinapiOpenGlFallback(window)

    test "closed fallback windows fail safely":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(64, 64))
      let fallback = newWinapiOpenGlFallback(window)
      window.close()
      expect OSError:
        fallback.makeCurrent()
      expect OSError:
        fallback.swapBuffers()

  suite "Win32 resize presentation":
    test "only opted-in size changes render inside WM_SIZE":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(320, 240))
      defer:
        window.close()
      window.firstStep()
      window.serviceWindow()
      var draws: seq[bool]
      var resized: IVec2
      window.eventsHandler.onResize = proc(e: ResizeEvent) =
        resized = e.size
      window.eventsHandler.onRender = proc(e: RenderEvent) =
        draws.add(e.frame.renderingResize)
        doAssert e.window.renderingResize == e.frame.renderingResize
        doAssert e.window.size == resized
        doAssert e.window.pixelBuffer.size == resized
      window.size = ivec2(360, 260)
      # With synchronization off the normal WM_PAINT drives size changes.
      # MoveWindow can return before the system delivers that paint.
      check RedrawWindow(window.handle, nil, 0, RdwInvalidate or RdwUpdateNow) != 0
      check resized == ivec2(360, 260)
      check draws.len == 0
      window.serviceWindow()
      check draws == @[false]
      window.rendersResizeSynchronously = true
      window.size = ivec2(400, 280)
      check draws == @[false, true]
      check resized == ivec2(400, 280)
      window.redraw()
      window.serviceWindow()
      check draws == @[false, true, false]

    test "a nested resize discards the old frame without recursive drawing":
      let window = newSoftwareRenderingWindowWinapi(size = ivec2(320, 240))
      defer:
        window.close()
      window.rendersResizeSynchronously = true
      window.firstStep()
      var drawing = false
      var sizes: seq[IVec2]
      var oldFrame: Frame
      window.eventsHandler.onRender = proc(e: RenderEvent) =
        doAssert not drawing
        if not e.frame.renderingResize:
          return
        drawing = true
        sizes.add(e.window.size)
        if sizes.len == 1:
          oldFrame = e.frame
          oldFrame.delay()
          e.window.size = ivec2(450, 320)
          doAssert e.window.pixelBuffer.size == sizes[0]
        drawing = false
      window.size = ivec2(400, 280)
      window.serviceWindow()
      check sizes == @[ivec2(400, 280), ivec2(450, 320)]
      check not oldFrame.finish()
      check window.pixelBuffer.size == sizes[^1]

    test "resize restores another window's OpenGL context":
      let first = newOpenglWindowWinapi(size = ivec2(320, 240))
      defer:
        first.close()
      let second = newOpenglWindowWinapi(size = ivec2(320, 240))
      defer:
        second.close()
      second.rendersResizeSynchronously = true
      second.firstStep()
      second.makeCurrent()
      let expected = wglGetCurrentContext()
      first.makeCurrent()
      let previous = wglGetCurrentContext()
      check previous != expected
      var drew = false
      second.eventsHandler.onRender = proc(e: RenderEvent) =
        drew = wglGetCurrentContext() == expected
      second.size = ivec2(400, 280)
      check drew
      check wglGetCurrentContext() == previous

  when compileOption("threads"):
    import std/os

    type ResizeJob = object
      frame: Frame
      handle: HWnd
      message: Uint

    var answered, accepted: bool
    var presentedOn: int

    proc recordPresentation(payload: pointer) {.nimcall.} =
      presentedOn = getThreadId()

    proc finishResize(job: ResizeJob) {.thread.} =
      sleep(15)
      # A swapchain operation may need the window thread to answer a message.
      # Use a timeout so a regression cannot leave the test blocked.
      var reply: DwordPtr
      {.cast(gcsafe).}:
        answered =
          SendMessageTimeoutW(
            job.handle, job.message, 0, 0, SmtoBlock, 2000, reply.addr
          ) != 0
      accepted = job.frame.finish(newFramePresentation(nil, recordPresentation))

    suite "Win32 threaded resize":
      for msg in [Uint(WmGetTextLength), Uint(WmClose)]:
        test "answer a worker message during resize: " & $msg:
          let window =
            newSoftwareRenderingWindowWinapi(size = ivec2(320, 240), title = "resize")
          defer:
            if window.opened:
              window.close()
          window.rendersResizeSynchronously = true
          window.firstStep()
          var worker: Thread[ResizeJob]
          var started = false
          presentedOn = 0
          window.eventsHandler.onRender = proc(e: RenderEvent) =
            if e.frame.renderingResize and not started:
              started = true
              e.frame.delay()
              createThread(
                worker,
                finishResize,
                ResizeJob(frame: e.frame, handle: window.handle, message: msg),
              )
          window.size = ivec2(400, 280)
          check started
          if started:
            joinThread(worker)
            check answered
            check window.closed == (msg == WmClose)
            check accepted == (msg != WmClose)
            check presentedOn == (if msg == WmClose: 0 else: getThreadId())
          window.eventsHandler.onRender = nil
