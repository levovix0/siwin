import std/[locks, monotimes]
when defined(windows) or defined(macosx):
  import std/times

when defined(windows):
  import winim/inc/[windef, winbase, winuser]
  import ./timeutils
  type FrameSignal* = Handle

  proc initFrameSignal*(event: var FrameSignal): bool =
    event = CreateEvent(nil, False, False, nil)
    event != 0

  proc signalFrame*(event: var FrameSignal) {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      discard SetEvent(event)

  proc closeFrameSignal*(event: var FrameSignal) {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      discard CloseHandle(event)

  proc waitUntil*(event: var FrameSignal, lock: var Lock, deadline: MonoTime): bool =
    # A worker may call SendMessage from inside a Vulkan swapchain operation.
    # Dispatch sent messages only. Leave input, paint and quit for the main loop.
    let ms =
      (deadline - getMonoTime()).inTimeoutMilliseconds(int32.high, int32.high - 1)
    release(lock)
    defer:
      acquire(lock)
    let status =
      MsgWaitForMultipleObjectsEx(1, event.addr, ms, QsSendMessage, MwmoInputAvailable)
    if status == WaitObject0 + 1:
      var msg: Msg
      discard PeekMessage(msg.addr, 0, 0, 0, PmNoRemove or PmQsSendMessage)
    result = status != WaitFailed

else:
  type FrameSignal* = Cond

  proc closeFrameSignal*(condition: var FrameSignal) =
    deinitCond(condition)

  proc signalFrame*(condition: var FrameSignal) =
    signal(condition)

  # Nim's Cond has no timed wait. Keep the platform differences here so the
  # window thread can sleep until a worker replies, with a monotonic deadline.
  when not defined(ios) and not defined(android) and
      (defined(macosx) or defined(linux) or defined(bsd)):
    import std/posix
    when defined(macosx):
      proc waitCondition(
        condition: var Cond, lock: var Lock, timeout: ptr Timespec
      ): cint {.importc: "pthread_cond_timedwait_relative_np", header: "<pthread.h>".}

    else:
      proc waitCondition(
        condition: var Cond, lock: var Lock, timeout: ptr Timespec
      ): cint {.importc: "pthread_cond_timedwait", header: "<pthread.h>".}

      proc initCondition(
        condition: var Cond, attr: ptr Pthread_condattr
      ): cint {.importc: "pthread_cond_init", header: "<pthread.h>".}

  proc initFrameSignal*(condition: var Cond): bool =
    when declared(initCondition):
      var attr: Pthread_condattr
      if pthread_condattr_init(attr.addr) != 0:
        return false
      defer:
        discard pthread_condattr_destroy(attr.addr)
      result =
        pthread_condattr_setclock(attr.addr, CLOCK_MONOTONIC) == 0 and
        initCondition(condition, attr.addr) == 0
    elif declared(waitCondition):
      initCond(condition)
      result = true

  proc waitUntil*(condition: var Cond, lock: var Lock, deadline: MonoTime): bool =
    when declared(waitCondition):
      # macOS takes a relative timeout. Other POSIX targets use the same
      # CLOCK_MONOTONIC timestamp as getMonoTime().
      when defined(macosx):
        let ns = (deadline - getMonoTime()).inNanoseconds
        if ns <= 0:
          return true
      else:
        let ns = deadline.ticks
      var timeout: Timespec
      timeout.tv_sec = typeof(timeout.tv_sec)(ns div 1_000_000_000)
      timeout.tv_nsec = clong(ns mod 1_000_000_000)
      let status = waitCondition(condition, lock, timeout.addr)
      result = status == 0 or status == ETIMEDOUT
