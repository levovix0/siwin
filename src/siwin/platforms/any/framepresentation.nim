import ../../siwindefs

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  import std/isolation

type
  FramePresentProc*[T] = proc(payload: var T) {.nimcall.}
    ## Presents an owned payload of type `T` on the window thread.
  FrameReleaseProc* = proc(payload: pointer) {.nimcall, gcsafe, raises: [].}
  RawFramePresentProc = proc(payload: pointer) {.nimcall.}

  FramePresentation* = object ## Move-only presentation and payload for one frame.
    payload: pointer
    present: RawFramePresentProc
    release: FrameReleaseProc

proc `=destroy`*(presentation: FramePresentation) {.siwin_destructor.} =
  if presentation.release != nil:
    presentation.release(presentation.payload)

proc `=wasMoved`*(presentation: var FramePresentation) =
  presentation.release = nil
  presentation.present = nil
  presentation.payload = nil

proc `=copy`*(dest: var FramePresentation, source: FramePresentation) {.error.}
proc `=dup`*(presentation: FramePresentation): FramePresentation {.error.}

proc newFramePresentation*(
    payload: pointer, present: RawFramePresentProc, release: FrameReleaseProc = nil
): FramePresentation =
  ## Transfers a payload in shared or foreign storage. Siwin calls `present`
  ## on the window thread if the frame is still current. `release`, when provided,
  ## runs exactly once after presentation or discard and must be safe on
  ## either thread. A borrowed payload must stay valid for the handoff.
  FramePresentation(payload: payload, present: present, release: release)

when defined(gcArc) or defined(gcOrc) or defined(gcAtomicArc):
  proc newFramePresentation*[T](
      value: sink Isolated[T], present: FramePresentProc[T]
  ): FramePresentation =
    ## Moves an isolated value into shared storage and destroys it after use.
    type Payload = object
      value: T
      present: FramePresentProc[T]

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
    newFramePresentation(payload, presentValue, releaseValue)

proc presentFrame*(presentation: FramePresentation): bool =
  ## Backend hook. A custom presentation replaces the usual surface swap.
  if presentation.present != nil:
    presentation.present(presentation.payload)
    return true
