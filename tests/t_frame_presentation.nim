import std/[atomics, importutils, monotimes, os, times]
import pkg/vmath
import siwin/platforms/any/window

privateAccess Window

var presentedOn, released, wakes: Atomic[int]

proc recordPresentation(payload: pointer) {.nimcall.} =
  doAssert cast[ptr int](payload)[] == 42
  when compileOption("threads"):
    presentedOn.store(getThreadId())
  else:
    presentedOn.store(1)

proc releasePayload(payload: pointer) {.nimcall, gcsafe, raises: [].} =
  deallocShared(payload)
  discard released.fetchAdd(1)

proc newPresentation(): FramePresentation =
  let payload = cast[ptr int](allocShared0(sizeof(int)))
  payload[] = 42
  newFramePresentation(payload, recordPresentation, releasePayload)

proc redrawNow(window: Window, resize = false): bool =
  window.redraw()
  window.serviceRender(resize)

proc delayed(window: Window): Frame =
  var token: Frame
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    e.frame.delay()
    token = e.frame
  doAssert not window.redrawNow()
  window.eventsHandler.onRender = nil
  doAssert window.hasRenderFrame()
  token

block immediateRedraw:
  let window = Window()
  var saved: RenderEvent
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    saved = e
    doAssert not e.window.hasRenderFrame()
  doAssert window.redrawNow()
  doAssert not window.hasRenderFrame()
  doAssert not window.serviceRender()
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    saved.frame.delay()
    doAssert not e.window.hasRenderFrame(), "old events cannot delay a new frame"
    e.frame.cancel()
  doAssert not window.redrawNow()
  window.eventsHandler.onRender = nil

when compileOption("threads"):
  type TestWindow = ref object of Window
    globals: SiwinGlobals

  method frameWaker(window: TestWindow): EventLoopWaker =
    window.globals.eventLoopWaker()

  proc wake(data: pointer) {.nimcall, gcsafe, raises: [].} =
    discard wakes.fetchAdd(1)

  proc finishOnRenderer(frame: Frame) {.thread.} =
    sleep(15)
    doAssert frame.finish(newPresentation())
    doAssert not frame.finish(newPresentation())

  for resize in [false, true]:
    let window = TestWindow(globals: SiwinGlobals())
    window.globals.installEventLoopWakeProc(wake)
    var renderer: Thread[Frame]
    presentedOn.store(0)
    released.store(0)
    wakes.store(0)
    window.eventsHandler.onRender = proc(e: RenderEvent) =
      doAssert e.frame.renderingResize == resize
      e.frame.delay()
      createThread(renderer, finishOnRenderer, e.frame)

    doAssert not window.redrawNow(resize),
      "a custom presentation replaces the native swap"
    if resize:
      doAssert presentedOn.load() == getThreadId(), "present before the resize returns"
    joinThread(renderer)
    if not resize:
      doAssert wakes.load() == 1
      if window.hasRenderFrame():
        doAssert presentedOn.load() == 0
        doAssert not window.serviceRender()
    else:
      doAssert wakes.load() == 0
    doAssert presentedOn.load() == getThreadId()
    doAssert released.load() == 2, "accepted and duplicate payloads each released once"
    doAssert not window.hasRenderFrame()
    window.eventsHandler.onRender = nil

block ordinaryRedraw:
  let window = Window()
  var token = window.delayed()
  var alias = token
  alias = alias
  var transferred = move alias
  doAssert not alias.finish()
  doAssert not window.serviceRender(), "no wait for ordinary worker frames"
  doAssert transferred.finish()
  doAssert window.serviceRender()
  doAssert not window.serviceRender()
  doAssert not token.finish()
  doAssert not Frame().finish()

block cancelledFrame:
  let window = Window()
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    e.frame.delay()
    e.frame.cancel()
    doAssert not e.frame.finish()
  doAssert not window.redrawNow(resize = true)
  doAssert not window.hasRenderFrame()

block supersededFrames:
  let window = Window()
  presentedOn.store(0)
  released.store(0)
  var old = window.delayed()
  let current = window.delayed()
  doAssert not old.finish(newPresentation())
  doAssert current.finish(newPresentation())
  old = window.delayed()
  doAssert released.load() == 2, "replacement releases even a finished payload"
  doAssert old.finish(newPresentation())
  window.m_size = ivec2(5, 6)
  doAssert not window.serviceRender()
  doAssert presentedOn.load() == 0 and released.load() == 3

block failedRender:
  let window = Window()
  released.store(0)
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    e.frame.delay()
    doAssert e.frame.finish(newPresentation())
    raise newException(ValueError, "render failed")
  try:
    discard window.redrawNow(resize = true)
    doAssert false
  except ValueError:
    discard
  doAssert released.load() == 1
  doAssert not window.hasRenderFrame()

block closedWindow:
  let window = Window()
  let token = window.delayed()
  released.store(0)
  doAssert token.finish(newPresentation())
  window.close()
  doAssert not window.serviceRender()
  doAssert released.load() == 1
  doAssert not token.finish()

block timeout:
  let window = Window()
  var token: Frame
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    e.frame.delay()
    token = e.frame
  let start = getMonoTime()
  doAssert not window.redrawNow(resize = true)
  doAssert getMonoTime() - start >= initDuration(seconds = 1)
  released.store(0)
  window.eventsHandler.onRender = proc(e: RenderEvent) =
    e.frame.delay()
    doAssert not token.finish(newPresentation())
    doAssert e.frame.finish()
  doAssert window.redrawNow(resize = true)
  doAssert released.load() == 1

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  import std/isolation

  type Pixels = object
    pixels: seq[int]

  proc `=destroy`(frame: var Pixels) =
    if frame.pixels.len > 0:
      discard released.fetchAdd(1)
    `=destroy`(frame.pixels)

  proc presentPixels(frame: var Pixels) {.nimcall.} =
    doAssert frame.pixels == @[1, 2, 3]
    presentedOn.store(1)

  block typedPresentation:
    let window = Window()
    presentedOn.store(0)
    released.store(0)
    let token = window.delayed()
    doAssert token.finish(
      newFramePresentation(isolate(Pixels(pixels: @[1, 2, 3])), presentPixels)
    )
    doAssert not window.serviceRender()
    doAssert presentedOn.load() == 1
    doAssert released.load() == 1
