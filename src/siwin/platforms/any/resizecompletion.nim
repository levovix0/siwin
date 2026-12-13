import std/[atomics, locks, monotimes, os, times]
import ../../siwindefs

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  import std/isolation

# Nim's Cond has no timed wait. Keep the platform differences here so the
# window thread can sleep until a worker replies, with a monotonic deadline.
when defined(windows):
  proc waitCondition(
    condition: var Cond, lock: var Lock, milliseconds: uint32
  ): int32 {.importc: "SleepConditionVariableCS", stdcall, dynlib: "kernel32".}
elif not defined(ios) and (defined(macosx) or defined(linux) or defined(bsd)):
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

proc initTimedCondition(condition: var Cond): bool =
  when declared(initCondition):
    var attr: Pthread_condattr
    if pthread_condattr_init(attr.addr) != 0:
      return false
    defer: discard pthread_condattr_destroy(attr.addr)
    result = pthread_condattr_setclock(attr.addr, CLOCK_MONOTONIC) == 0 and
      initCondition(condition, attr.addr) == 0
  elif declared(waitCondition):
    initCond(condition)
    result = true

proc waitUntil(condition: var Cond, lock: var Lock, deadline: MonoTime): bool =
  when defined(windows):
    let ns = (deadline - getMonoTime()).inNanoseconds
    result = ns <= 0 or waitCondition(condition, lock, uint32((ns + 999_999) div 1_000_000)) != 0
  elif declared(waitCondition):
    # macOS takes a relative timeout. Other POSIX targets use the same
    # CLOCK_MONOTONIC timestamp as getMonoTime().
    when defined(macosx):
      let ns = (deadline - getMonoTime()).inNanoseconds
      if ns <= 0: return true
    else:
      let ns = deadline.ticks
    var timeout: Timespec
    timeout.tv_sec = typeof(timeout.tv_sec)(ns div 1_000_000_000)
    timeout.tv_nsec = clong(ns mod 1_000_000_000)
    let status = waitCondition(condition, lock, timeout.addr)
    result = status == 0 or status == ETIMEDOUT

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
    changed: Cond
    timedWait: bool
    pending: bool
    presentation: ResizePresentation

  ResizeCompletion* = object
    ## Each frame gets its own handle. A late reply cannot complete another resize.
    state: ptr ResizeCompletionState

proc `=destroy`*(presentation: ResizePresentation) {.siwin_destructor.} =
  if presentation.release != nil:
    presentation.release(presentation.payload)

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
    if state.timedWait:
      deinitCond(state.changed)
    deinitLock(state.lock)
    deallocShared(state)

proc `=copy`(dest: var ResizeCompletion, source: ResizeCompletion) =
  if source.state != nil:
    discard source.state.owners.fetchAdd(1, moRelaxed)
  `=destroy`(dest)
  dest.state = source.state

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
  let state = cast[ptr ResizeCompletionState](allocShared0(sizeof(ResizeCompletionState)))
  state.owners.store(1, moRelaxed)
  state.pending = true
  initLock(state.lock)
  state.timedWait = initTimedCondition(state.changed)
  result.state = state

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
    if not state.pending:
      return false
    state.presentation = move presentation
    state.pending = false
    if state.timedWait:
      signal(state.changed)
    result = true

proc finishResizeCompletion*(completion: ResizeCompletion, waitForFrame: bool) =
  let state = completion.state
  if state == nil:
    return
  let deadline = getMonoTime() + initDuration(seconds = 1)
  var presentation: ResizePresentation
  withLock state.lock:
    while waitForFrame and state.pending and getMonoTime() < deadline:
      if not state.timedWait or not waitUntil(state.changed, state.lock, deadline):
        release(state.lock)
        sleep(1)
        acquire(state.lock)
    state.pending = false
    presentation = move state.presentation
  if waitForFrame and presentation.present != nil:
    presentation.present(presentation.payload)
