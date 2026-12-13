## In a --noMain -d:siwinUIKitStep build UIKit runs on the main thread and
## NimMain owns the application thread. Only one side runs at a time. While
## waiting for a frame, step handles synchronous input and lifecycle callbacks.
## UIKit must also be able to answer requests from inside those callbacks
## (e.g. bringing up the keyboard in response to a touch).
when defined(siwinUIKitStep):
  when not compileOption("noMain"):
    {.error: "Compile with --noMain when using -d:siwinUIKitStep".}
  when not compileOption("threads"):
    {.error: "siwinUIKitStep needs --threads:on for thread-local Nim runtime state".}
  import std/posix
  from ../any/window import Window, closed
  import ./bindings

  type
    Task = proc()
    Turn = object
      ready: pointer
      task: ptr Task

  var
    ui, app: Turn
    cmdCount {.exportc.}: cint
    cmdLine {.exportc.}: cstringArray
    pool = NSAutoreleasePool.alloc().init()

  proc NimMain() {.cdecl, importc.}
  proc exit(code: cint) {.cdecl, importc, header: "<stdlib.h>", noreturn.}
  proc dispatch_semaphore_create(value: clong): pointer {.cdecl, importc.}
  proc dispatch_semaphore_signal(s: pointer): clong {.cdecl, importc, discardable.}
  proc dispatch_semaphore_wait(
    s: pointer, timeout: uint64
  ): clong {.cdecl, importc, discardable.}

  proc waitForTurn(own, peer: var Turn, window: Window = nil) =
    while true:
      dispatch_semaphore_wait(own.ready, high(uint64))
      let task = own.task
      if task == nil:
        return
      own.task = nil
      task[]()
      # A callback can close the window and stop the display link, so step
      # cannot always wait for another frame.
      if window != nil and window.closed:
        return
      dispatch_semaphore_signal(peer.ready)

  proc transfer(own, peer: var Turn, task: ptr Task = nil, window: Window = nil) =
    # The caller stays blocked until its borrowed task has returned. A nil
    # task returns control to the other loop (scene connection or next frame).
    peer.task = task
    dispatch_semaphore_signal(peer.ready)
    waitForTurn(own, peer, window)

  proc onUIKit(task: Task) =
    transfer(app, ui, addr task)

  proc onApplication(task: Task) =
    transfer(ui, app, addr task)

  proc resumeApplication*() =
    transfer(ui, app)

  proc yieldToUIKit*(window: Window = nil) =
    pool.drain()
    pool = NSAutoreleasePool.alloc().init()
    transfer(app, ui, window = window)

  proc runProgram(data: pointer): pointer {.noconv.} =
    NimMain()
    pool.drain()
    exit(programResult.cint)

  proc startProgram*(argc: cint, argv: cstringArray) =
    cmdCount = argc
    cmdLine = argv
    ui.ready = dispatch_semaphore_create(0)
    app.ready = dispatch_semaphore_create(0)
    var thread: Pthread
    if pthread_create(addr thread, nil, runProgram, nil) != 0:
      exit(1)
    # Let Nim initialize its runtime and request a window before starting UIKit.
    waitForTurn(ui, app)

template withUIKit*(body: untyped) =
  when defined(siwinUIKitStep):
    onUIKit(
      proc() =
        body
    )
  else:
    body

template withApplication*(body: untyped) =
  when defined(siwinUIKitStep):
    onApplication(
      proc() =
        body
    )
  else:
    body
