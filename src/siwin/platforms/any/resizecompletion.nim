import std/[atomics, locks, monotimes, os, times]
import ../../siwindefs

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  import std/isolation

const hasTimedCondition =
  defined(windows) or (not defined(ios) and
    (defined(macosx) or defined(linux) or defined(bsd)))

when defined(windows):
  proc waitCondition(
    condition: var Cond, lock: var Lock, milliseconds: uint32
  ): int32 {.importc: "SleepConditionVariableCS", stdcall, dynlib: "kernel32".}
elif hasTimedCondition:
  import std/posix

  when defined(macosx):
    proc waitCondition(
      condition: var Cond, lock: var Lock, timeout: ptr Timespec
    ): cint {.importc: "pthread_cond_timedwait_relative_np", header: "<pthread.h>".}
  else:
    proc waitCondition(
      condition: var Cond, lock: var Lock, timeout: ptr Timespec
    ): cint {.importc: "pthread_cond_timedwait", header: "<pthread.h>".}
    proc initCondition(condition: var Cond, attr: ptr Pthread_condattr): cint
      {.importc: "pthread_cond_init", header: "<pthread.h>".}

type
  ResizePresentProc*[T] = proc(payload: var T) {.nimcall.}
    ## Presents an owned payload of type `T` on the window thread.
  ResizeReleaseProc* = proc(payload: pointer) {.nimcall, gcsafe, raises: [].}
  RawResizePresentProc = proc(payload: pointer) {.nimcall.}

  ResizePresentation* = object
    ## Move-only presentation and payload for one synchronized resize frame.
    payload: pointer
    present: RawResizePresentProc
    release: ResizeReleaseProc

  ResizeCompletionState = object
    owners: Atomic[int]
    lock: Lock
    when hasTimedCondition:
      changed: Cond
      timedWait: bool
    ready, finished: bool
    presentation: ResizePresentation

  ResizeCompletion* = object
    ## A copyable handle to finish one resize frame from a render thread.
    state: ptr ResizeCompletionState

proc `=destroy`*(presentation: ResizePresentation) {.siwin_destructor.} =
  if presentation.release != nil:
    presentation.release(presentation.payload)

proc `=wasMoved`*(presentation: var ResizePresentation) =
  presentation.payload = nil
  presentation.present = nil
  presentation.release = nil

proc `=copy`*(dest: var ResizePresentation, source: ResizePresentation) {.error.}
proc `=dup`*(presentation: ResizePresentation): ResizePresentation {.error.}

when compileOption("mm", "refc"):
  proc `=deepCopy`(state: ptr ResizeCompletionState): ptr ResizeCompletionState =
    # Refc's thread argument copy traverses fields without using `=copy`.
    if state != nil:
      discard state.owners.fetchAdd(1, moRelaxed)
    state

proc `=destroy`(completion: ResizeCompletion) {.siwin_destructor.} =
  let state = completion.state
  if state != nil and state.owners.fetchSub(1, moAcquireRelease) == 1:
    `=destroy`(state.presentation)
    when hasTimedCondition:
      deinitCond(state.changed)
    deinitLock(state.lock)
    deallocShared(state)

proc `=wasMoved`(completion: var ResizeCompletion) =
  completion.state = nil

proc `=copy`(dest: var ResizeCompletion, source: ResizeCompletion) =
  if source.state != nil:
    discard source.state.owners.fetchAdd(1, moRelaxed)
  `=destroy`(dest)
  dest.state = source.state

proc `=dup`(completion: ResizeCompletion): ResizeCompletion =
  if completion.state != nil:
    discard completion.state.owners.fetchAdd(1, moRelaxed)
    result.state = completion.state

proc newResizePresentation*(
    payload: pointer, present: RawResizePresentProc, release: ResizeReleaseProc = nil,
): ResizePresentation =
  ## Transfers a payload in shared or foreign storage. Siwin calls `present`
  ## on the window thread if the frame is accepted. `release`, when provided,
  ## runs exactly once after presentation or discard and must be safe on
  ## either thread. A borrowed payload must stay valid for the handoff.
  ResizePresentation(payload: payload, present: present, release: release)

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  proc newResizePresentation*[T](
      value: sink Isolated[T], present: ResizePresentProc[T],
  ): ResizePresentation =
    ## Moves an isolated value into shared storage and destroys it after use.
    type Payload = object
      value: T
      present: ResizePresentProc[T]

    proc presentValue(raw: pointer) {.nimcall.} =
      let payload = cast[ptr Payload](raw)
      payload.present(payload.value)

    proc releaseValue(raw: pointer) {.nimcall, gcsafe, raises: [].} =
      let payload = cast[ptr Payload](raw)
      `=destroy`(payload.value)
      deallocShared(payload)

    let payload = cast[ptr Payload](allocShared0(sizeof(Payload)))
    payload.value = value.extract()
    payload.present = present
    newResizePresentation(payload, presentValue, releaseValue)

proc newResizeCompletion*(): ResizeCompletion =
  result.state = cast[ptr ResizeCompletionState](allocShared0(sizeof(ResizeCompletionState)))
  result.state.owners.store(1, moRelaxed)
  initLock(result.state.lock)
  when hasTimedCondition:
    when defined(windows) or defined(macosx):
      initCond(result.state.changed)
      result.state.timedWait = true
    else:
      var attr: Pthread_condattr
      if pthread_condattr_init(attr.addr) == 0:
        result.state.timedWait = pthread_condattr_setclock(attr.addr, CLOCK_MONOTONIC) == 0 and
          initCondition(result.state.changed, attr.addr) == 0
        discard pthread_condattr_destroy(attr.addr)
      if not result.state.timedWait:
        initCond(result.state.changed)

func isNil*(completion: ResizeCompletion): bool =
  ## Whether Siwin did not grant a completion for this render.
  completion.state == nil

proc complete*(
    completion: ResizeCompletion,
    presentation: sink ResizePresentation = default(ResizePresentation),
): bool {.gcsafe, discardable.} =
  ## Signals that the frame is ready. Siwin runs an optional `presentation`
  ## on the window thread while finishing the resize. Returns false if the
  ## handle is empty, already signaled, or the resize has ended. In that case
  ## the supplied presentation is discarded and its payload is released.
  let state = completion.state
  if state == nil:
    return false
  withLock state.lock:
    if state.ready or state.finished:
      return false
    state.presentation = move presentation
    state.ready = true
    when hasTimedCondition:
      if state.timedWait:
        signal(state.changed)
    result = true

proc waitForChange(state: ptr ResizeCompletionState, timeout: Duration) =
  when hasTimedCondition:
    if state.timedWait:
      when defined(windows):
        let milliseconds = ((timeout.inNanoseconds + 999_999) div 1_000_000).uint32
        if waitCondition(state.changed, state.lock, milliseconds) != 0:
          return
      else:
        var time: Timespec
        let clockReady =
          when defined(macosx): true
          else: clock_gettime(CLOCK_MONOTONIC, time) == 0
        if clockReady:
          let nanoseconds = time.tv_nsec.int64 + timeout.inNanoseconds
          time.tv_sec = typeof(time.tv_sec)(time.tv_sec.int64 + nanoseconds div 1_000_000_000)
          time.tv_nsec = clong(nanoseconds mod 1_000_000_000)
          let status = waitCondition(state.changed, state.lock, time.addr)
          if status == 0 or status == ETIMEDOUT:
            return

  release(state.lock)
  sleep(1)
  acquire(state.lock)

proc finishResizeCompletion*(completion: ResizeCompletion, waitForFrame: bool) =
  let state = completion.state
  if state == nil:
    return
  let deadline = getMonoTime() + initDuration(seconds = 1)
  var presentation: ResizePresentation
  withLock state.lock:
    while waitForFrame and not state.ready:
      let remaining = deadline - getMonoTime()
      if remaining <= DurationZero:
        break
      state.waitForChange(remaining)
    state.finished = true
    presentation = move state.presentation
  if waitForFrame and presentation.present != nil:
    presentation.present(presentation.payload)
