import std/[assertions, atomics, importutils, isolation, monotimes, os, times]
import siwin/platforms/any/window

privateAccess Window

var presentedOn: Atomic[int]

proc recordPresentation() =
  when compileOption("threads"):
    presentedOn.store(getThreadId())
  else:
    presentedOn.store(1)

when compileOption("threads"):
  proc finishOnRenderer(completion: ResizeCompletion) {.thread.} =
    sleep(15)
    doAssert completion.complete(isolate(ResizePresentation(recordPresentation)))
    doAssert not completion.complete()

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
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    completion = event.deferResizeCompletion()
    doAssert completion.complete(isolate(ResizePresentation(recordPresentation)))
    event.window.close()

  window.dispatchWindowRender()
  doAssert presentedOn.load() == 0
  doAssert not completion.complete()

block timeout:
  let window = Window(m_renderingResize: true)
  var completion: ResizeCompletion
  window.eventsHandler.onRender = proc(event: RenderEvent) =
    completion = event.deferResizeCompletion()

  let start = getMonoTime()
  window.dispatchWindowRender()
  doAssert getMonoTime() - start >= initDuration(seconds = 1)
  doAssert not completion.complete()
