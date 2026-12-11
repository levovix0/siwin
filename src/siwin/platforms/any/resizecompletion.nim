import std/[atomics, isolation, locks, monotimes, os, times]
import ../../siwindefs

type
  ResizePresentation* = proc() {.closure.}
    ## Optional presentation work to run on the window thread before the
    ## native resize finishes. Transfer it with `std/isolation`.

  ResizeCompletionState = object
    owners: Atomic[int]
    lock: Lock
    ready, finished: bool
    presentation: Isolated[ResizePresentation]

  ResizeCompletion* = object
    ## A copyable handle to finish one resize frame from a render thread.
    state: ptr ResizeCompletionState

proc `=destroy`(completion: ResizeCompletion) {.siwin_destructor.} =
  let state = completion.state
  if state != nil and state.owners.fetchSub(1, moAcquireRelease) == 1:
    `=destroy`(state.presentation)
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

proc newResizeCompletion*(): ResizeCompletion =
  result.state = cast[ptr ResizeCompletionState](allocShared0(sizeof(ResizeCompletionState)))
  result.state.owners.store(1, moRelaxed)
  initLock(result.state.lock)

func isNil*(completion: ResizeCompletion): bool =
  ## Whether Siwin did not grant a completion for this render.
  completion.state == nil

proc complete*(
    completion: ResizeCompletion,
    presentation: sink Isolated[ResizePresentation] = default(Isolated[ResizePresentation]),
): bool {.gcsafe, discardable.} =
  ## Signals that the frame is ready. Siwin runs an optional `presentation`
  ## on the window thread while finishing the resize. Returns false if the
  ## handle is empty, already signaled, or the resize has ended. In that case
  ## the supplied presentation is discarded and its captures are released.
  let state = completion.state
  if state == nil:
    return false
  withLock state.lock:
    if state.ready or state.finished:
      return false
    state.presentation = move presentation
    state.ready = true
    result = true

proc finishResizeCompletion*(completion: ResizeCompletion, waitForFrame: bool) =
  let state = completion.state
  if state == nil:
    return
  let deadline = getMonoTime() + initDuration(seconds = 1)
  var presentation: Isolated[ResizePresentation]
  while true:
    withLock state.lock:
      if state.ready or not waitForFrame or getMonoTime() >= deadline:
        state.finished = true
        presentation = move state.presentation
        break
    sleep(1)
  if waitForFrame:
    let present = presentation.extract()
    if present != nil:
      present()
