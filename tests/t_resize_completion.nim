import std/[assertions, atomics, importutils, monotimes, os, times]
import siwin/platforms/any/window

privateAccess Window

var presentedOn, released: Atomic[int]

proc recordPresentation(payload: pointer) {.nimcall.} =
  doAssert cast[ptr int](payload)[] == 42
  when compileOption("threads"):
    presentedOn.store(getThreadId())
  else:
    presentedOn.store(1)

proc releasePayload(payload: pointer) {.nimcall, gcsafe, raises: [].} =
  deallocShared(payload)
  discard released.fetchAdd(1)

proc newPresentation(): ResizePresentation =
  let payload = cast[ptr int](allocShared0(sizeof(int)))
  payload[] = 42
  newResizePresentation(payload, recordPresentation, releasePayload)

when compileOption("threads"):
  proc finishOnRenderer(completion: ResizeCompletion) {.thread.} =
    sleep(15)
    doAssert completion.complete(newPresentation())
    doAssert not completion.complete(newPresentation())

  block threadedPresentation:
    let window = Window(m_renderingResize: true)
    var renderer: Thread[ResizeCompletion]
    window.eventsHandler.onRender = proc(event: RenderEvent) =
      let completion = event.deferResizeCompletion()
      doAssert not completion.isNil
      doAssert event.deferResizeCompletion().isNil
      createThread(renderer, finishOnRenderer, completion)
      doAssert presentedOn.load() == 0

    window.dispatchWindowRender()
    joinThread(renderer)
    doAssert presentedOn.load() == getThreadId()
    doAssert released.load() == 2
    window.eventsHandler.onRender = nil

  block workerExitsBeforePresentation:
    let window = Window(m_renderingResize: true)
    presentedOn.store(0)
    released.store(0)
    window.eventsHandler.onRender = proc(event: RenderEvent) =
      let completion = event.deferResizeCompletion()
      var renderer: Thread[ResizeCompletion]
      createThread(renderer, finishOnRenderer, completion)
      joinThread(renderer)
      doAssert presentedOn.load() == 0
      doAssert released.load() == 1, "only the rejected duplicate has been released"

    window.dispatchWindowRender()
    doAssert presentedOn.load() == getThreadId()
    doAssert released.load() == 2
    window.eventsHandler.onRender = nil

block ordinaryRedraw:
  let window = Window()
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    doAssert event.deferResizeCompletion().isNil
  window.dispatchWindowRender()
  doAssert RenderEvent(window: window).deferResizeCompletion().isNil
  doAssert not ResizeCompletion().complete()

block closedWindow:
  let window = Window(m_renderingResize: true)
  var completion: ResizeCompletion
  presentedOn.store(0)
  released.store(0)
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    completion = event.deferResizeCompletion()
    doAssert completion.complete(newPresentation())
    event.window.close()

  window.dispatchWindowRender()
  doAssert presentedOn.load() == 0
  doAssert released.load() == 1
  doAssert not completion.complete()

block timeout:
  presentedOn.store(0)
  let window = Window(m_renderingResize: true)
  var completion: ResizeCompletion
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    completion = event.deferResizeCompletion()

  let start = getMonoTime()
  window.dispatchWindowRender()
  doAssert getMonoTime() - start >= initDuration(seconds = 1)
  # A reply for the expired frame must not satisfy the next resize.
  released.store(0)
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    let next = event.deferResizeCompletion()
    doAssert not completion.complete(newPresentation())
    doAssert next.complete()
  window.dispatchWindowRender()
  doAssert released.load() == 1
  doAssert presentedOn.load() == 0

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  import std/isolation

  type Frame = object
    pixels: seq[int]

  proc `=destroy`(frame: var Frame) =
    if frame.pixels.len > 0:
      discard released.fetchAdd(1)
    `=destroy`(frame.pixels)

  proc presentFrame(frame: var Frame) {.nimcall.} =
    doAssert frame.pixels == @[1, 2, 3]
    presentedOn.store(1)

  block typedPresentation:
    let window = Window(m_renderingResize: true)
    presentedOn.store(0)
    released.store(0)
    window.eventsHandler.onRender = proc(event: RenderEvent) =
      let completion = event.deferResizeCompletion()
      let present: ResizePresentProc[Frame] = presentFrame
      doAssert completion.complete(
        newResizePresentation(isolate(Frame(pixels: @[1, 2, 3])), present)
      )
    window.dispatchWindowRender()
    doAssert presentedOn.load() == 1
    doAssert released.load() == 1
