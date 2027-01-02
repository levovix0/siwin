import std/[atomics, dynlib, importutils, tables, times, monotimes, os, unicode, uri, sequtils, strutils, strformat, math]
import pkg/[vmath]
from pkg/darwin/opengl/cgltypes import CGLContextObj
from pkg/darwin/quartz_core/calayer import CALayer
from pkg/darwin/quartz_core/cametal_layer import CAMetalLayer
from pkg/darwin/objc/runtime import ObjcClass, ID, SEL, alloc, new, addClass, selector, callSuper
import ../../[siwindefs]
import ../../[colorutils]
import ../any/[window, clipboards, windowUtils]
import ./[modifierstate, extras]

{.passL: "-framework Cocoa".}

privateAccess Window
privateAccess SiwinGlobals
privateAccess EventLoopWaker

type DispatchQueue = pointer

proc dispatchTime(baseTime: uint64, delta: int64): uint64
  {.importc: "dispatch_time", header: "<dispatch/dispatch.h>".}
proc dispatchGlobalQueue(identifier: int, flags: uint): DispatchQueue
  {.importc: "dispatch_get_global_queue", header: "<dispatch/dispatch.h>".}
proc dispatchAfter(
  deadline: uint64,
  queue: DispatchQueue,
  context: pointer,
  callback: proc(context: pointer) {.cdecl.},
) {.importc: "dispatch_after_f", header: "<dispatch/dispatch.h>".}

template autoreleasepool(body: untyped) =
  let pool = NSAutoreleasePool.alloc().init()
  try:
    body
  finally:
    pool.release()

proc isFlipped(v: NSView): bool {.objc: "isFlipped".}
proc layer(v: NSView): CALayer {.objc: "layer".}
proc removeFromSuperview(v: NSView) {.objc: "removeFromSuperview".}
proc setOpaque(window: NSWindow, opaque: BOOL) {.objc: "setOpaque:".}
proc clearColor(cls: typedesc[NSColor]): NSColor {.objc: "clearColor".}
proc setOpaque(layer: CALayer, opaque: BOOL) {.objc: "setOpaque:".}
proc inLiveResize(view: NSView): bool {.objc: "inLiveResize".}
proc getRectsExposedDuringLiveResize(
  view: NSView, rects: ptr NSRect, count: ptr NSInteger
) {.objc: "getRectsExposedDuringLiveResize:count:".}
proc setNeedsDisplayInRect(view: NSView, rect: NSRect) {.objc: "setNeedsDisplayInRect:".}

let openGlFramework = loadLib("/System/Library/Frameworks/OpenGL.framework/OpenGL")
siwin_loadDynlibIfExists openGlFramework:
  proc CGLGetCurrentContext(): CGLContextObj {.raises: [].}
  proc CGLSetCurrentContext(context: CGLContextObj): cint {.raises: [].}
  proc CGLRetainContext(context: CGLContextObj): CGLContextObj {.raises: [].}
  proc CGLReleaseContext(context: CGLContextObj) {.raises: [].}

type
  NSVisualEffectView = ptr object of NSView

  NSVisualEffectMaterial {.size: sizeof(NSInteger).} = enum
    NSVisualEffectMaterialAppearanceBased = 0
    NSVisualEffectMaterialLight = 1
    NSVisualEffectMaterialDark = 2
    NSVisualEffectMaterialTitlebar = 3
    NSVisualEffectMaterialPopover = 6
    NSVisualEffectMaterialSidebar = 7
    NSVisualEffectMaterialHUDWindow = 13

  NSVisualEffectBlendingMode {.size: sizeof(NSInteger).} = enum
    NSVisualEffectBlendingModeBehindWindow = 0
    NSVisualEffectBlendingModeWithinWindow = 1

  NSVisualEffectState {.size: sizeof(NSInteger).} = enum
    NSVisualEffectStateFollowsWindowActiveState = 0
    NSVisualEffectStateActive = 1
    NSVisualEffectStateInactive = 2

proc setMaterial(view: NSVisualEffectView, material: NSVisualEffectMaterial) {.objc: "setMaterial:".}
proc setBlendingMode(view: NSVisualEffectView, mode: NSVisualEffectBlendingMode) {.objc: "setBlendingMode:".}
proc setState(view: NSVisualEffectView, state: NSVisualEffectState) {.objc: "setState:".}

type
  SiwinGlobalsCocoa* = ref SiwinGlobalsCocoaObj
  SiwinGlobalsCocoaObj* = object of SiwinGlobals

  ScreenCocoa* = ref object of Screen
    id: int32
    handle: NSScreen

  WindowCocoa* = ref WindowCocoaObj
  WindowCocoaObj* = object of Window
    handle: NsWindow
    ownedRenderingView: NSView
    backdropContentView: NSView
    backdropViews: seq[NSVisualEffectView]
    trackingArea: NSTrackingArea
    updatingTrackingAreas: bool
    markedText: NSString
    inputContextIssuedCommand: bool
    lastClickTime: array[MouseButton, MonoTime]
    lastDragStatus: DragStatus
    m_canBecomeKeyWindow: bool
    m_canBecomeMainWindow: bool
  
  WindowCocoaSoftwareRendering* = ref object of WindowCocoa
    softwareImage: NSImage
    softwareRep: NSBitmapImageRep
    softwarePresentEnabled*: bool
      ## Present the pixel buffer after each render. Disable it when another
      ## presenter, such as a CAMetalLayer, owns the window's visible content.

  WindowCocoaOpengl* = ref object of WindowCocoa
    openglPresentEnabled*: bool
      ## Make the GL context current and flush it around each render. Disable it
      ## when another presenter, such as a CAMetalLayer, owns the window's
      ## visible content, so the platform thread skips unused GL flushes.

  WindowCocoaMetal* = ref object of WindowCocoa

  ClipboardCocoa* = ref object of Clipboard

  ClipboardCocoaDnd* = ref object of Clipboard
    activePasteboard: NSPasteboard

template softwareView(window: WindowCocoaSoftwareRendering): NSImageView =
  cast[NSImageView](window.ownedRenderingView)

template openglView(window: WindowCocoaOpengl): NSOpenGLView =
  cast[NSOpenGLView](window.ownedRenderingView)

template metalView(window: WindowCocoaMetal): NSView =
  window.ownedRenderingView

var cocoaWakeWakers: seq[EventLoopWaker]

proc `=destroy`(globals: SiwinGlobalsCocoaObj) {.siwin_destructor.} =
  let wakeState = globals.eventLoopState
  cast[SiwinGlobals](globals.addr).shutdownEventLoopWakeState()

  var index = 0
  while index < cocoaWakeWakers.len:
    if cocoaWakeWakers[index].state == wakeState:
      cocoaWakeWakers.delete(index)
    else:
      inc index

var
  initialized: bool
  appDelegateClass, windowClass, softwareViewClass, openglViewClass, metalViewClass: ObjcClass
  windows: seq[WindowCocoa]
  legacyCocoaGlobals: SiwinGlobalsCocoa
  cocoaTimeoutGeneration: Atomic[int64]
proc init

const
  wakeEventSubtype = 0x5349'i16 # "SI"
  wakeEventMarker = 0x534957494E57414B'i64 # "SIWINWAK"
  timeoutEventMarker = 0x534957494E54494D'i64 # "SIWINTIM"

type CocoaTimeoutRequest = object
  generation: int64

proc isWakeEvent(event: NSEvent): bool =
  event.kind == NSApplicationDefined and
    event.subtype == wakeEventSubtype and
    event.data1 == wakeEventMarker.NSInteger

proc isTimeoutEvent(event: NSEvent): bool =
  event.kind == NSApplicationDefined and
    event.subtype == wakeEventSubtype and
    event.data1 == timeoutEventMarker.NSInteger

proc postWakeEvent(_: pointer) {.gcsafe, raises: [].} =
  if not initialized or NSApp == nil:
    return

  try:
    autoreleasepool:
      let event = NSEvent.applicationEventWithType(
        NSApplicationDefined,
        NSMakePoint(0, 0),
        0,
        0,
        0,
        nil,
        wakeEventSubtype,
        wakeEventMarker.NSInteger,
        0,
      )
      if event != nil:
        NSApp.postEvent(event, false)
  except:
    discard

proc postTimeoutEvent(data: pointer) {.cdecl, gcsafe, raises: [].} =
  let request = cast[ptr CocoaTimeoutRequest](data)
  let generation = request.generation
  deallocShared(request)

  if not initialized or NSApp == nil:
    return

  try:
    autoreleasepool:
      let event = NSEvent.applicationEventWithType(
        NSApplicationDefined,
        NSMakePoint(0, 0),
        0,
        0,
        0,
        nil,
        wakeEventSubtype,
        timeoutEventMarker.NSInteger,
        generation.NSInteger,
      )
      if event != nil:
        NSApp.postEvent(event, false)
  except:
    discard

proc scheduleCocoaTimeout(timeout: Duration): int64 =
  result = cocoaTimeoutGeneration.fetchAdd(1) + 1
  let request = cast[ptr CocoaTimeoutRequest](
    allocShared0(sizeof(CocoaTimeoutRequest))
  )
  request.generation = result
  dispatchAfter(
    dispatchTime(0, timeout.inNanoseconds),
    dispatchGlobalQueue(0, 0),
    request,
    postTimeoutEvent,
  )

proc newCocoaGlobals*(): SiwinGlobalsCocoa =
  init()
  result = SiwinGlobalsCocoa()
  result.installEventLoopWakeProc(postWakeEvent)
  cocoaWakeWakers.add(result.eventLoopWaker())

proc legacyGlobals(): SiwinGlobalsCocoa =
  if legacyCocoaGlobals == nil:
    legacyCocoaGlobals = newCocoaGlobals()
  legacyCocoaGlobals

proc consumeCocoaWake() =
  var activeWakers = newSeqOfCap[EventLoopWaker](cocoaWakeWakers.len)
  for waker in cocoaWakeWakers:
    if waker.consumeEventLoopWake():
      activeWakers.add(waker)
  cocoaWakeWakers = move(activeWakers)

proc currentStyleMask(window: WindowCocoa): NSWindowStyleMask =
  result =
    if window.m_frameless:
      if window.m_resizable:
        NSWindowStyleMaskMiniaturizable or NSWindowStyleMaskResizable or NSWindowStyleMaskBorderless
      else:
        NSWindowStyleMaskMiniaturizable or NSWindowStyleMaskBorderless
    else:
      if window.m_resizable:
        NSWindowStyleMaskMiniaturizable or NSWindowStyleMaskResizable or NSWindowStyleMaskTitled or NSWindowStyleMaskClosable
      else:
        NSWindowStyleMaskMiniaturizable or NSWindowStyleMaskTitled or NSWindowStyleMaskClosable
  if window.m_customTitlebar and not window.m_frameless:
    result = result or NSWindowStyleMaskFullSizeContentView

proc applyCustomTitlebarState(window: WindowCocoa) =
  if window.handle == nil:
    return
  window.handle.setTitlebarAppearsTransparent(window.m_customTitlebar)
  window.handle.setTitleVisibility(
    if window.m_customTitlebar:
      NSWindowTitleHidden
    else:
      NSWindowTitleVisible
  )

proc autoresizeWidthHeight(): NSAutoresizingMaskOptions =
  cast[NSAutoresizingMaskOptions](
    cast[uint](NSViewWidthSizable) or cast[uint](NSViewHeightSizable)
  )

proc applyTransparentState(window: WindowCocoa) =
  if window.handle == nil or not window.m_transparent:
    return
  window.handle.setOpaque(false)
  window.handle.setBackgroundColor(NSColor.clearColor())

proc `=destroy`(window: WindowCocoaObj) {.siwin_destructor.} =
  if window.addr[].m_closed:
    return

  window.addr[].m_closed = true
  discardRenderFrame(window.addr[].m_frame)

  let handle = window.handle
  window.addr[].handle = nil
  let view = window.ownedRenderingView
  window.addr[].ownedRenderingView = nil
  # The view retains its own reference until it removes the tracking area.
  if window.trackingArea != nil:
    window.trackingArea.release()
    window.addr[].trackingArea = nil

  if windows.len > 0:
    var i = 0
    while i < windows.len:
      let w = windows[i]
      if w == nil or w.handle == nil or cast[ID](w.handle) == cast[ID](handle):
        windows.del i
      else:
        inc i

  if handle != nil:
    try:
      close handle
    except:
      discard
  if view != nil:
    view.release()

proc renderingView(window: WindowCocoa): NSView =
  window.ownedRenderingView

proc ensureBackdropContentView(window: WindowCocoa): bool =
  if window.backdropContentView != nil:
    return true

  let renderingView = window.renderingView()
  if window.handle == nil or renderingView == nil:
    return false

  window.backdropContentView = cast[NSView](getClass("NSView").alloc()).initWithFrame(
    window.handle.contentView.frame
  )
  if window.backdropContentView == nil:
    return false

  window.backdropContentView.setAutoresizingMask(autoresizeWidthHeight())
  renderingView.setAutoresizingMask(autoresizeWidthHeight())
  window.handle.setContentView(window.backdropContentView)
  window.backdropContentView.addSubview(renderingView)
  window.backdropContentView.release()
  true

proc restoreRenderingView(window: WindowCocoa) =
  if window.backdropContentView == nil or window.handle == nil:
    return

  let renderingView = window.renderingView()
  if renderingView != nil:
    renderingView.removeFromSuperview()
    window.handle.setContentView(renderingView)
    if window.m_focused:
      discard window.handle.makeFirstResponder(renderingView)
  window.backdropContentView = nil

proc toCocoaMaterial(material: WindowBackdropMaterial): NSVisualEffectMaterial =
  case material
  of wbmLight:
    NSVisualEffectMaterialLight
  of wbmDark:
    NSVisualEffectMaterialDark
  of wbmTitlebar:
    NSVisualEffectMaterialTitlebar
  of wbmSidebar:
    NSVisualEffectMaterialSidebar
  of wbmHud:
    NSVisualEffectMaterialHUDWindow
  of wbmPopover:
    NSVisualEffectMaterialPopover
  of wbmDefault:
    NSVisualEffectMaterialAppearanceBased

proc clearBackdropViews(window: WindowCocoa) =
  for view in window.backdropViews:
    if view != nil:
      cast[NSView](view).removeFromSuperview()
  window.backdropViews.setLen(0)

proc regionFrame(window: WindowCocoa, region: WindowVisualRegion): NSRect =
  let
    bounds = window.backdropContentView.bounds
    scale = max(1'f32, window.uiScale)
    x = region.pos.x.float64 / scale.float64
    y = region.pos.y.float64 / scale.float64
    w = max(1'i32, region.size.x).float64 / scale.float64
    h = max(1'i32, region.size.y).float64 / scale.float64

  if window.backdropContentView.isFlipped():
    NSMakeRect(x, y, w, h)
  else:
    NSMakeRect(x, bounds.size.height - y - h, w, h)

proc addBackdropView(window: WindowCocoa, frame: NSRect, autoresize: bool) =
  let visualEffectClass = getClass("NSVisualEffectView")
  if visualEffectClass.isNil:
    return

  let effect = cast[NSVisualEffectView](cast[NSView](visualEffectClass.alloc()).initWithFrame(frame))
  if effect == nil:
    return

  effect.setBlendingMode(NSVisualEffectBlendingModeBehindWindow)
  effect.setState(NSVisualEffectStateFollowsWindowActiveState)
  effect.setMaterial(
    if window.m_backdrop.kind == wbkMaterial:
      window.m_backdrop.material.toCocoaMaterial()
    else:
      NSVisualEffectMaterialAppearanceBased
  )
  if autoresize:
    cast[NSView](effect).setAutoresizingMask(autoresizeWidthHeight())

  window.backdropContentView.addSubview(cast[NSView](effect))
  window.backdropViews.add(effect)
  effect.release()

proc rebuildBackdropSubviews(window: WindowCocoa) =
  let renderingView = window.renderingView()
  if window.backdropContentView == nil or renderingView == nil:
    return

  renderingView.removeFromSuperview()
  window.clearBackdropViews()

  if window.m_backdrop.kind != wbkNone:
    if window.m_backdrop.regions.len == 0:
      window.addBackdropView(window.backdropContentView.bounds, autoresize = true)
    else:
      for region in window.m_backdrop.regions:
        if region.size.x > 0 and region.size.y > 0:
          window.addBackdropView(window.regionFrame(region), autoresize = false)

  window.backdropContentView.addSubview(renderingView)
  if window.m_focused:
    discard window.handle.makeFirstResponder(renderingView)

proc applyBackdropState(window: WindowCocoa) =
  if not window.ensureBackdropContentView():
    return
  window.applyTransparentState()
  if window of WindowCocoaOpengl:
    var opaque = 0'i32
    window.WindowCocoaOpengl.openglView.openGLContext.setValues(
      opaque.addr,
      NSOpenGLContextParameterSurfaceOpacity,
    )
  elif window of WindowCocoaMetal and window.WindowCocoaMetal.metalView != nil:
    let metalLayer = window.WindowCocoaMetal.metalView.layer()
    if metalLayer != nil:
      metalLayer.setOpaque(false)
  window.rebuildBackdropSubviews()


proc findWindow(windows: seq[WindowCocoa], window: Id): WindowCocoa =
  for w in windows:
    if w == nil or w.handle == nil:
      continue

    if cast[ID](w.handle) == window:
      return w

    let contentView = w.handle.contentView
    if contentView != nil and cast[ID](contentView) == window:
      return w

    let renderingView = w.renderingView()
    if renderingView != nil and cast[ID](renderingView) == window:
      return w


proc keycodeToKey(code: uint16): Key =
  case code
  of 0x1d: Key.n0
  of 0x12: Key.n1
  of 0x13: Key.n2
  of 0x14: Key.n3
  of 0x15: Key.n4
  of 0x17: Key.n5
  of 0x16: Key.n6
  of 0x1a: Key.n7
  of 0x1c: Key.n8
  of 0x19: Key.n9
  of 0x00: Key.a
  of 0x0b: Key.b
  of 0x08: Key.c
  of 0x02: Key.d
  of 0x0e: Key.e
  of 0x03: Key.f
  of 0x05: Key.g
  of 0x04: Key.h
  of 0x22: Key.i
  of 0x26: Key.j
  of 0x28: Key.k
  of 0x25: Key.l
  of 0x2e: Key.m
  of 0x2d: Key.n
  of 0x1f: Key.o
  of 0x23: Key.p
  of 0x0c: Key.q
  of 0x0f: Key.r
  of 0x01: Key.s
  of 0x11: Key.t
  of 0x20: Key.u
  of 0x09: Key.v
  of 0x0d: Key.w
  of 0x07: Key.x
  of 0x10: Key.y
  of 0x06: Key.z
  of 0x32: Key.tilde
  of 0x1b: Key.minus
  of 0x18: Key.equal
  of 0x33: Key.backspace
  of 0x30: Key.tab
  of 0x21: Key.lbracket
  of 0x1e: Key.rbracket
  of 0x2a: Key.backslash
  of 0x39: Key.capsLock
  of 0x29: Key.semicolon
  of 0x27: Key.quote
  of 0x24: Key.enter
  of 0x38: Key.lshift
  of 0x2b: Key.comma
  of 0x2f: Key.dot
  of 0x2c: Key.slash
  of 0x3c: Key.rshift
  of 0x3b: Key.lcontrol
  of 0x37: Key.lsystem
  of 0x3a: Key.lalt
  of 0x31: Key.space
  of 0x3d: Key.ralt
  of 0x36: Key.rsystem
  of 0x6e: Key.menu
  of 0x3e: Key.rcontrol
  of 0x75: Key.del
  of 0x73: Key.home
  of 0x77: Key.End
  of 0x72: Key.insert
  of 0x74: Key.pageUp
  of 0x79: Key.pageDown
  of 0x35: Key.escape
  of 0x7e: Key.up
  of 0x7d: Key.down
  of 0x7b: Key.left
  of 0x7c: Key.right
  of 0x7a: Key.f1
  of 0x78: Key.f2
  of 0x63: Key.f3
  of 0x76: Key.f4
  of 0x60: Key.f5
  of 0x61: Key.f6
  of 0x62: Key.f7
  of 0x64: Key.f8
  of 0x65: Key.f9
  of 0x6d: Key.f10
  of 0x67: Key.f11
  of 0x6f: Key.f12
  of 0x47: Key.numLock
  of 0x52: Key.npad0
  of 0x53: Key.npad1
  of 0x54: Key.npad2
  of 0x55: Key.npad3
  of 0x56: Key.npad4
  of 0x57: Key.npad5
  of 0x58: Key.npad6
  of 0x59: Key.npad7
  of 0x5b: Key.npad8
  of 0x5c: Key.npad9
  of 0x41: Key.npadDot
  of 0x4c: Key.enter
  of 0x45: Key.add
  of 0x4e: Key.subtract
  of 0x43: Key.multiply
  of 0x4b: Key.divide
  of 0x51: Key.equal
  else: Key.unknown

proc modifierSet(flags: NSEventModifierFlags): set[ModifierKey] =
  let bitset = cast[uint64](flags)
  if (bitset and cast[uint64](NSEventModifierFlagShift)) != 0:
    result.incl ModifierKey.shift
  if (bitset and cast[uint64](NSEventModifierFlagControl)) != 0:
    result.incl ModifierKey.control
  if (bitset and cast[uint64](NSEventModifierFlagOption)) != 0:
    result.incl ModifierKey.alt
  if (bitset and cast[uint64](NSEventModifierFlagCommand)) != 0:
    result.incl ModifierKey.system
  if (bitset and cast[uint64](NSEventModifierFlagCapsLock)) != 0:
    result.incl ModifierKey.capsLock

proc updateModifiers(window: WindowCocoa, event: NSEvent): set[ModifierKey] =
  let eventModifiers = modifierSet(event.modifierFlags)
  if tryCurrentModifierState(result):
    # CGEvent flags are more reliable for modifier keys while key chords are active.
    if ModifierKey.capsLock in eventModifiers:
      result.incl ModifierKey.capsLock
  else:
    result = eventModifiers
  window.keyboard.modifiers = result

proc refreshModifiers(window: WindowCocoa) =
  if not window.m_focused:
    return
  var modifiers: set[ModifierKey]
  if tryCurrentModifierState(modifiers):
    if ModifierKey.capsLock in window.keyboard.modifiers:
      modifiers.incl ModifierKey.capsLock
    window.keyboard.modifiers = modifiers

proc releaseAllInput(window: WindowCocoa) =
  window.keyboard.modifiers = {}
  for key in window.keyboard.pressed:
    window.keyboard.pressed.excl key
    if window.eventsHandler.onKey != nil:
      window.eventsHandler.onKey(KeyEvent(
        window: window,
        key: key,
        pressed: false,
        repeated: false,
        generated: true,
        modifiers: window.keyboard.modifiers,
      ))

  for button in window.mouse.pressed:
    window.mouse.pressed.excl button
    window.clicking.excl button
    if window.eventsHandler.onMouseButton != nil:
      window.eventsHandler.onMouseButton(MouseButtonEvent(
        window: window,
        button: button,
        pressed: false,
        generated: true,
      ))

const
  CocoaMimeTextUriList = "text/uri-list"
  CocoaMimePublicFileUrl = "public.file-url"
  CocoaMimeLegacyFileNames = "NSFilenamesPboardType"

proc pushUnique(values: var seq[string], value: string) =
  if value.len > 0 and value notin values:
    values.add value

proc nsDataToString(data: NSData): string =
  if data == nil:
    return ""

  let n = data.len
  if n <= 0:
    return ""

  result = newString(n)
  data.getBytes(result[0].addr, n)

proc stringToNSData(data: string): NSData =
  if data.len <= 0:
    return NSData.emptyData()

  var bytes = newSeq[byte](data.len)
  copyMem(bytes[0].addr, data[0].unsafeAddr, data.len)
  NSData.withBytes(bytes)

proc emptyClipboardContent(kind: ClipboardContentKind, mimeType: string): ClipboardContent =
  if kind == ClipboardContentKind.other:
    ClipboardContent(kind: ClipboardContentKind.other, mimeType: mimeType)
  else:
    ClipboardContent(kind: kind)

proc constructClipboardContent(
  data: sink string, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  case kind
  of ClipboardContentKind.text:
    ClipboardContent(kind: ClipboardContentKind.text, text: data)

  of ClipboardContentKind.files:
    let uris = data.splitLines
    var files: seq[string]
    for uri in uris:
      let uri = uri.strip()
      if uri.len == 0 or uri.startsWith("#"):
        continue

      let parsed = parseUri(uri)
      if parsed.scheme == "file":
        files.add parsed.path.decodeUrl
      elif parsed.scheme.len == 0 and parsed.path.len > 0:
        files.add parsed.path

    ClipboardContent(kind: ClipboardContentKind.files, files: files)

  of ClipboardContentKind.other:
    ClipboardContent(kind: ClipboardContentKind.other, mimeType: mimeType, data: data)

proc pasteboardMimeTypes(pasteboard: NSPasteboard): seq[string] =
  if pasteboard == nil:
    return

  let items = pasteboard.pasteboardItems()
  if items == nil:
    return

  for item in items:
    if item == nil:
      continue
    let types = item.types()
    if types == nil:
      continue
    for mimeType in types:
      result.pushUnique($mimeType)

proc inferAvailableKinds(mimeTypes: openArray[string]): set[ClipboardContentKind] =
  if mimeTypes.len > 0:
    result.incl ClipboardContentKind.other

  for mimeType in mimeTypes:
    if mimeType in [
      "public.utf8-plain-text",
      "public.plain-text",
      "text/plain",
      "text/plain;charset=utf-8",
      "STRING",
      "TEXT",
      "NSStringPboardType",
    ]:
      result.incl ClipboardContentKind.text

    if mimeType in [CocoaMimeTextUriList, CocoaMimePublicFileUrl, CocoaMimeLegacyFileNames]:
      result.incl ClipboardContentKind.files

  if NSPasteboardTypeString != nil and $NSPasteboardTypeString in mimeTypes:
    result.incl ClipboardContentKind.text

proc refreshClipboardAvailability(clipboard: Clipboard, pasteboard: NSPasteboard) =
  if clipboard == nil:
    return

  clipboard.availableMimeTypes = pasteboard.pasteboardMimeTypes()
  clipboard.availableKinds = inferAvailableKinds(clipboard.availableMimeTypes)

proc dataStringsForMimeType(pasteboard: NSPasteboard, mimeType: string): seq[string] =
  if pasteboard == nil or mimeType.len == 0:
    return

  let mimeTypeNs = @mimeType
  let items = pasteboard.pasteboardItems()
  if items != nil:
    for item in items:
      if item == nil:
        continue
      let data = item.dataForType(mimeTypeNs)
      if data != nil:
        result.add nsDataToString(data)

  if result.len == 0:
    let data = pasteboard.dataForType(mimeTypeNs)
    if data != nil:
      result.add nsDataToString(data)

proc bestMimeType(
  availableMimeTypes: openArray[string], kind: ClipboardContentKind, mimeType: string
): string =
  case kind
  of ClipboardContentKind.text:
    let nativeType =
      if NSPasteboardTypeString != nil: $NSPasteboardTypeString
      else: "public.utf8-plain-text"
    for candidate in [
      nativeType,
      "public.utf8-plain-text",
      "public.plain-text",
      "text/plain;charset=utf-8",
      "text/plain",
      "STRING",
      "TEXT",
      "NSStringPboardType",
    ]:
      if candidate in availableMimeTypes:
        return candidate

  of ClipboardContentKind.files:
    for candidate in [CocoaMimeTextUriList, CocoaMimePublicFileUrl, CocoaMimeLegacyFileNames]:
      if candidate in availableMimeTypes:
        return candidate

  of ClipboardContentKind.other:
    if mimeType in availableMimeTypes:
      return mimeType

proc updateDragClipboard(clipboard: ClipboardCocoaDnd, pasteboard: NSPasteboard): bool =
  let
    prevKinds = clipboard.availableKinds
    prevMimeTypes = clipboard.availableMimeTypes

  clipboard.activePasteboard = pasteboard
  clipboard.refreshClipboardAvailability(pasteboard)
  clipboard.availableKinds != prevKinds or clipboard.availableMimeTypes != prevMimeTypes

proc clearDragClipboard(clipboard: ClipboardCocoaDnd): bool =
  result = clipboard.availableKinds != {} or clipboard.availableMimeTypes.len > 0
  clipboard.activePasteboard = nil
  clipboard.availableKinds = {}
  clipboard.availableMimeTypes = @[]

proc notifyDragClipboardChanged(window: WindowCocoa) =
  let clipboard = window.m_dragndropClipboard
  if clipboard.onContentChanged != nil:
    clipboard.onContentChanged(ClipboardContentChangedEvent(
      clipboard: clipboard,
      availableKinds: clipboard.availableKinds,
      availableMimeTypes: clipboard.availableMimeTypes,
    ))

proc updateDragClipboard(window: WindowCocoa, pasteboard: NSPasteboard) =
  let clipboard = window.m_dragndropClipboard.ClipboardCocoaDnd
  if clipboard.updateDragClipboard(pasteboard):
    window.notifyDragClipboardChanged()

proc clearDragClipboard(window: WindowCocoa) =
  let clipboard = window.m_dragndropClipboard.ClipboardCocoaDnd
  if clipboard.clearDragClipboard():
    window.notifyDragClipboardChanged()

proc dragOperation(status: DragStatus): NSDragOperation =
  if status == DragStatus.accepted:
    NSDragOperationCopy
  else:
    NSDragOperationNone


proc screenCountCocoa*(): int32 =
  let screens = NSScreen.screens()
  if screens == nil:
    return 0
  screens.len.int32

proc defaultScreenCocoa*(): ScreenCocoa =
  let
    screens = NSScreen.screens()
    mainScreen = mainScreen()

  if screens != nil and screens.len > 0:
    new result
    if mainScreen != nil:
      for i in 0..<screens.len:
        let screen = screens[i]
        if screen == mainScreen:
          result.id = i.int32
          result.handle = screen
          return
      result.id = 0
      result.handle = mainScreen
      return
    result.id = 0
    result.handle = screens[0]
    return

  new result
  result.id = 0
  result.handle = mainScreen

proc screenCocoa*(number: int32): ScreenCocoa =
  let screens = NSScreen.screens()
  if screens == nil or screens.len == 0:
    return defaultScreenCocoa()

  if number in 0..<screens.len.int32:
    new result
    result.id = number
    result.handle = screens[number.int]
    return

  defaultScreenCocoa()

method number*(screen: ScreenCocoa): int32 = screen.id

method width*(screen: ScreenCocoa): int32 =
  if screen == nil or screen.handle == nil:
    return 0
  let frame = screen.handle.frame
  (frame.size.width * screen.handle.scaleFactor).int32

method height*(screen: ScreenCocoa): int32 =
  if screen == nil or screen.handle == nil:
    return 0
  let frame = screen.handle.frame
  (frame.size.height * screen.handle.scaleFactor).int32

method destruct(window: WindowCocoa) {.base.} =
  `=destroy` window[]


template pushEvent(eventsHandler: WindowEventsHandler, event, args) =
  if eventsHandler.event != nil:
    eventsHandler.event(args)


proc initWindowCocoa(
  window: WindowCocoa,
  size: IVec2, screen: ScreenCocoa,
  fullscreen, frameless, transparent: bool
) =
  init()

  window.m_size = size
  window.m_resizable = true
  window.m_frameless = frameless
  window.m_transparent = transparent
  window.m_canBecomeKeyWindow = true
  window.m_canBecomeMainWindow = true
  window.m_customTitlebar = false

  var x = 0.0
  var y = 0.0
  if screen != nil and screen.handle != nil:
    let frame = screen.handle.frame
    x = frame.origin.x + (frame.size.width - size.x.float64) / 2
    y = frame.origin.y + (frame.size.height - size.y.float64) / 2

  window.handle = cast[NSWindow](windowClass.alloc()).initWithContentRect(
    NsMakeRect(x, y, size.x.float64, size.y.float64),
    window.currentStyleMask(),
    NsBackingStoreBuffered,
    false
  )
  window.applyTransparentState()
  window.applyCustomTitlebarState()
  windows.add window

  window.m_clipboard = ClipboardCocoa(
    availableKinds: {ClipboardContentKind.text},
    availableMimeTypes: @[]
  )
  window.m_selectionClipboard = window.m_clipboard
  window.m_dragndropClipboard = ClipboardCocoaDnd(availableKinds: {}, availableMimeTypes: @[])

proc resizeSoftwarePixelBuffer(window: WindowCocoaSoftwareRendering, size: IVec2) =
  let w = max(1, size.x)
  let h = max(1, size.y)

  if window.softwareView != nil and window.softwareImage != nil:
    window.softwareView.setImage(nil)
  if window.softwareImage != nil:
    window.softwareImage.release()
    window.softwareImage = nil
  if window.softwareRep != nil:
    window.softwareRep.release()
    window.softwareRep = nil

  window.softwareRep = NSBitmapImageRep.alloc().initWithBitmapDataPlanes(
    nil,
    w,
    h,
    8,
    4,
    true,
    false,
    @"NSCalibratedRGBColorSpace",
    0,
    w * 4,
    32
  )

  if window.softwareRep != nil:
    window.softwareImage = NSImage.alloc().initWithSize(NSMakeSize(w.float64, h.float64))
    window.softwareImage.addRepresentation(cast[NSImageRep](window.softwareRep))
    window.softwareView.setImage(window.softwareImage)
    window.softwareView.setNeedsDisplay(true)

proc presentSoftwarePixelBuffer(window: WindowCocoaSoftwareRendering) =
  if window.softwareView != nil:
    window.softwareView.setNeedsDisplay(true)

proc initWindowCocoaSoftwareRendering*(
  window: WindowCocoaSoftwareRendering,
  size: IVec2, screen: ScreenCocoa,
  fullscreen, frameless, transparent: bool,
) =
  initWindowCocoa(window, size, screen, fullscreen, frameless, transparent)
  window.ownedRenderingView =
    cast[NSView](softwareViewClass.alloc()).initWithFrame(window.handle.contentView.frame)
  window.softwareView.setImageScaling(NSImageScaleAxesIndependently)

  window.handle.setDelegate(cast[NSObject](window.handle))
  window.handle.setContentView(cast[NSView](window.softwareView))
  discard window.handle.makeFirstResponder(cast[NSView](window.softwareView))
  discard cast[NSView](window.softwareView).registerForDraggedTypes(
    arrayWithObjects[NSString](NSPasteboardTypeString, @"text/uri-list", @"public.file-url")
  )
  window.handle.setRestorable(false)
  window.softwarePresentEnabled = true
  window.resizeSoftwarePixelBuffer(window.m_size)


proc initWindowCocoaOpengl*(
  window: WindowCocoaOpengl,
  size: IVec2, screen: ScreenCocoa,
  fullscreen, frameless, transparent: bool,
  vsync: bool, msaa: int32,
) =
  if CGLGetCurrentContext == nil or CGLSetCurrentContext == nil or
      CGLRetainContext == nil or CGLReleaseContext == nil:
    raise OSError.newException("OpenGL/CGL is not available")

  initWindowCocoa(window, size, screen, fullscreen, frameless, transparent)
  let
    pixelFormatAttribs = [
      NSOpenGLPFADoubleBuffer,
      NSOpenGLPFASampleBuffers, if msaa != 0: 1 else: 0,
      NSOpenGLPFASamples, msaa.uint32,
      NSOpenGLPFAAccelerated,
      NSOpenGLPFADoubleBuffer,
      NSOpenGLPFAColorSize, 32,
      NSOpenGLPFAAlphaSize, 8,
      NSOpenGLPFADepthSize, 24,
      NSOpenGLPFAStencilSize, 8,
      NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion4_1Core,
      0
    ]
    pixelFormat = NSOpenGLPixelFormat.alloc().initWithAttributes(
      pixelFormatAttribs[0].unsafeAddr
    )

  let view = cast[NSOpenGLView](openglViewClass.alloc()).initWithFrame(
    window.handle.contentView.frame,
    pixelFormat
  )
  if pixelFormat != nil:
    pixelFormat.release()
  window.ownedRenderingView = cast[NSView](view)
  window.openglView.setWantsBestResolutionOpenGLSurface(true)
  window.openglPresentEnabled = true

  window.openglView.openGLContext.makeCurrentContext()

  var swapInterval: int32 = if vsync: 1 else: 0
  window.openglView.openGLContext.setValues(
    swapInterval.addr,
    NSOpenGLContextParameterSwapInterval
  )

  var opaque: int32 = if transparent: 0 else: 1
  window.openglView.openGLContext.setValues(
    opaque.addr,
    NSOpenGLContextParameterSurfaceOpacity
  )

  window.handle.setDelegate(cast[NSObject](window.handle))
  window.handle.setContentView(cast[NSView](window.openglView))
  discard window.handle.makeFirstResponder(cast[NSView](window.openglView))
  discard cast[NSView](window.openglView).registerForDraggedTypes(
    arrayWithObjects[NSString](NSPasteboardTypeString, @"text/uri-list", @"public.file-url")
  )
  window.handle.setRestorable(false)

proc initWindowCocoaMetal*(
  window: WindowCocoaMetal,
  size: IVec2, screen: ScreenCocoa,
  fullscreen, frameless, transparent: bool,
) =
  initWindowCocoa(window, size, screen, fullscreen, frameless, transparent)
  window.ownedRenderingView = cast[NSView](metalViewClass.alloc()).initWithFrame(
    window.handle.contentView.frame
  )
  window.metalView.setWantsLayer(true)
  let metalLayer = CAMetalLayer.alloc().init()
  if transparent:
    cast[CALayer](metalLayer).setOpaque(false)
  window.metalView.setLayer(cast[CALayer](metalLayer))
  metalLayer.release()

  window.handle.setDelegate(cast[NSObject](window.handle))
  window.handle.setContentView(window.metalView)
  discard window.handle.makeFirstResponder(window.metalView)
  discard window.metalView.registerForDraggedTypes(
    arrayWithObjects[NSString](NSPasteboardTypeString, @"text/uri-list", @"public.file-url")
  )
  window.handle.setRestorable(false)


method `frameless=`*(window: WindowCocoa, v: bool) =
  if window.m_frameless == v: return
  window.m_frameless = v
  window.handle.setStyleMask(window.currentStyleMask())


method `title=`*(window: WindowCocoa, title: string) =
  autoreleasepool:
    window.handle.setTitle(@title)


method `cursor=`*(window: WindowCocoa, cursor: Cursor) =
  if window.m_cursor.kind == builtin and cursor.kind == builtin and window.m_cursor.builtin == cursor.builtin: return
  window.m_cursor = cursor


method `visible=`*(window: WindowCocoa, v: bool) =
  if window.m_visible == v:
    return
  window.m_visible = v
  autoreleasepool:
    if v:
      if window.canBecomeKeyWindow:
        window.handle.makeKeyAndOrderFront(cast[ID](nil))
      else:
        window.handle.orderFront(cast[ID](nil))
    else:
      window.handle.orderOut(cast[ID](nil))

method canBecomeKeyWindow*(window: WindowCocoa): bool =
  window.m_canBecomeKeyWindow

method canBecomeMainWindow*(window: WindowCocoa): bool =
  window.m_canBecomeMainWindow

method uiScale*(window: WindowCocoa): float32 =
  if window == nil or window.handle == nil:
    return 1'f32

  let contentView = window.handle.contentView
  if contentView != nil:
    let bounds = contentView.bounds
    if bounds.size.width > 0 and bounds.size.height > 0:
      let backing = contentView.convertRectToBacking(bounds)
      if backing.size.width > 0 and backing.size.height > 0:
        return (backing.size.width / bounds.size.width).float32

  window.handle.scaleFactor.float32

method `canBecomeKeyWindow=`*(window: WindowCocoa, v: bool) =
  window.m_canBecomeKeyWindow = v

method `canBecomeMainWindow=`*(window: WindowCocoa, v: bool) =
  window.m_canBecomeMainWindow = v

method close*(window: WindowCocoa) =
  if window.m_closed:
    return
  # Event handlers can still be releasing an in-flight renderer from this view.
  let view = window.ownedRenderingView
  window.ownedRenderingView = nil
  defer:
    if view != nil:
      view.release()
  `=destroy` window[]
  window.eventsHandler.pushEvent onClose, CloseEvent(window: window)

method `size=`*(window: WindowCocoa, v: IVec2) =
  if v.x <= 0 or v.y <= 0:
    raise RangeDefect.newException("size must be > 0")

  if window.fullscreen:
    window.fullscreen = false

  let frame = window.handle.frame
  let contentRect = window.handle.contentRectForFrameRect(frame)
  let borderW = frame.size.width - contentRect.size.width
  let borderH = frame.size.height - contentRect.size.height
  window.handle.setFrame(
    NSMakeRect(
      frame.origin.x,
      frame.origin.y,
      v.x.float64 + borderW,
      v.y.float64 + borderH
    ),
    true
  )

method `pos=`*(window: WindowCocoa, v: IVec2) =
  if window.m_pos == v:
    return
  window.m_pos = v
  if window.fullscreen:
    return

  let frame = window.handle.frame
  var y = frame.origin.y
  let screen = window.handle.screen
  if screen != nil:
    let screenFrame = screen.frame
    y = screenFrame.size.height - v.y.float64 - frame.size.height - 1

  window.handle.setFrame(
    NSMakeRect(v.x.float64, y, frame.size.width, frame.size.height),
    true
  )

proc framePos*(window: WindowCocoa): IVec2 =
  if window == nil or window.handle == nil:
    return window.m_pos

  let frame = window.handle.frame
  let screen = window.handle.screen
  result = window.m_pos
  if screen != nil:
    let screenFrame = screen.frame
    result = vec2(
      frame.origin.x,
      screenFrame.size.height - frame.origin.y - frame.size.height - 1
    ).ivec2

proc contentPos*(window: WindowCocoa): IVec2 =
  let framePos = window.framePos()
  if window == nil or window.handle == nil:
    return framePos

  let frame = window.handle.frame
  let contentRect = window.handle.contentRectForFrameRect(frame)
  let leftInset = contentRect.origin.x - frame.origin.x
  let topInset =
    frame.size.height -
    ((contentRect.origin.y - frame.origin.y) + contentRect.size.height)
  result = ivec2(
    framePos.x + leftInset.int32,
    framePos.y + topInset.int32,
  )

proc syncPosFromHandle(window: WindowCocoa) =
  if window == nil or window.handle == nil:
    return
  window.m_pos = window.framePos()

proc toPoints(distance: int32, scale: float32): int32 =
  if scale <= 0'f32:
    return distance
  round(distance.float64 / scale.float64).int32

proc toPoints(size: IVec2, scale: float32): IVec2 =
  ivec2(
    max(1'i32, toPoints(size.x, scale)),
    max(1'i32, toPoints(size.y, scale)),
  )

proc setContentSizeInPoints(window: WindowCocoa, size: IVec2) =
  let frame = window.handle.frame
  let contentRect = window.handle.contentRectForFrameRect(frame)
  let borderW = frame.size.width - contentRect.size.width
  let borderH = frame.size.height - contentRect.size.height
  window.handle.setFrame(
    NSMakeRect(
      frame.origin.x,
      frame.origin.y,
      size.x.float64 + borderW,
      size.y.float64 + borderH
    ),
    true
  )

proc applyPopupPlacement(window: WindowCocoa, placement: PopupPlacement) =
  window.m_popupPlacement = placement

  if not window.m_isPopup:
    return

  let parent = window.parentWindow
  if parent == nil:
    return

  let popupSize = placement.popupSize()
  let parentScale = max(1'f32, parent.uiScale)
  let popupSizePoints = popupSize.toPoints(parentScale)
  if window.m_size != popupSize:
    window.m_size = popupSize
    if window of WindowCocoaSoftwareRendering:
      window.WindowCocoaSoftwareRendering.resizeSoftwarePixelBuffer(popupSize)
  window.setContentSizeInPoints(popupSizePoints)

  let parentContentPos =
    if parent of WindowCocoa:
      parent.WindowCocoa.contentPos()
    else:
      parent.pos
  window.pos = parentContentPos + placement.popupRelativePos().toPoints(parentScale)

method `fullscreen=`*(window: WindowCocoa, v: bool) =
  if window.m_fullscreen == v:
    return
  window.m_fullscreen = v

  if v and window.m_maximized:
    window.m_maximized = false
    window.eventsHandler.pushEvent onStateBoolChanged, StateBoolChangedEvent(
      window: window, kind: StateBoolChangedEventKind.maximized, value: false
    )

  window.handle.toggleFullScreen(cast[ID](nil))
  window.eventsHandler.pushEvent onStateBoolChanged, StateBoolChangedEvent(
    window: window, kind: StateBoolChangedEventKind.fullscreen, value: v
  )

method `maximized=`*(window: WindowCocoa, v: bool) =
  if window.m_maximized == v:
    return
  if window.fullscreen:
    window.fullscreen = false
  window.m_maximized = v

  if window.handle.isZoomed().bool != v:
    window.handle.zoom(cast[ID](nil))

  window.eventsHandler.pushEvent onStateBoolChanged, StateBoolChangedEvent(
    window: window, kind: StateBoolChangedEventKind.maximized, value: v
  )

method `minimized=`*(window: WindowCocoa, v: bool) =
  if window.m_minimized == v:
    return
  window.m_minimized = v
  if v:
    window.releaseAllInput()
    window.handle.miniaturize(cast[ID](nil))
  else:
    window.handle.deminiaturize(cast[ID](nil))

method `resizable=`*(window: WindowCocoa, v: bool) =
  if window.m_resizable == v:
    return
  window.m_resizable = v
  window.handle.setStyleMask(window.currentStyleMask())

method `customTitlebar=`*(window: WindowCocoa, v: bool) =
  if window.customTitlebar == v:
    return
  procCall window.Window.`customTitlebar=`(v)
  window.handle.setStyleMask(window.currentStyleMask())
  window.applyCustomTitlebarState()

method supportsCustomTitlebar*(window: WindowCocoa): bool =
  true

method visualCapabilities*(window: WindowCocoa): set[WindowVisualCapability] =
  if not getClass("NSVisualEffectView").isNil:
    result.incl wvcBackdropBlur
    result.incl wvcBackdropBlurRegion
    result.incl wvcBackdropMaterial

method trySetBackdrop*(window: WindowCocoa, config: WindowBackdropConfig): bool =
  if config.kind == wbkNone:
    window.m_backdrop = WindowBackdropConfig(kind: wbkNone)
    window.clearBackdropViews()
    window.restoreRenderingView()
    return true

  if not window.transparent:
    return false
  if config.kind == wbkMaterial and wvcBackdropMaterial notin window.visualCapabilities:
    return false
  if config.kind == wbkBlur and wvcBackdropBlur notin window.visualCapabilities:
    return false
  if config.regions.len > 0 and wvcBackdropBlurRegion notin window.visualCapabilities:
    return false
  for region in config.regions:
    if region.size.x <= 0 or region.size.y <= 0:
      return false
  if not window.ensureBackdropContentView():
    return false

  window.m_backdrop = config
  window.applyBackdropState()
  true

method `minSize=`*(window: WindowCocoa, v: IVec2) =
  if v.x <= 0 or v.y <= 0:
    window.m_minSize = ivec2()
    window.handle.setMinSize(NSMakeSize(0, 0))
  else:
    window.m_minSize = v
    window.handle.setMinSize(NSMakeSize(v.x.float64, v.y.float64))

method `maxSize=`*(window: WindowCocoa, v: IVec2) =
  if v.x <= 0 or v.y <= 0:
    window.m_maxSize = ivec2()
    window.handle.setMaxSize(NSMakeSize(1_000_000, 1_000_000))
  else:
    window.m_maxSize = v
    window.handle.setMaxSize(NSMakeSize(v.x.float64, v.y.float64))

method `placement=`*(window: WindowCocoa, v: PopupPlacement) =
  window.applyPopupPlacement(v)

method reposition*(window: WindowCocoa, v: PopupPlacement) =
  window.placement = v

method `icon=`*(window: WindowCocoa, _: nil.typeof) =
  if NSApp == nil:
    discard NSApplication.sharedApplication()
  if NSApp == nil:
    return
  NSApp.setApplicationIconImage(cast[NSImage](nil))

method `icon=`*(window: WindowCocoa, v: PixelBuffer) =
  if v.size.x * v.size.y == 0:
    window.icon = nil
    return
  if NSApp == nil:
    discard NSApplication.sharedApplication()
  if NSApp == nil:
    return

  let sourceFormat = v.format
  var buffer = v
  convertPixelsInplace(buffer.data, buffer.size, sourceFormat, PixelBufferFormat.rgba_32bit)

  let rep = NSBitmapImageRep.alloc().initWithBitmapDataPlanes(
    nil,
    buffer.size.x.int,
    buffer.size.y.int,
    8,
    4,
    true,
    false,
    @"NSCalibratedRGBColorSpace",
    0,
    (buffer.size.x * 4).int,
    32
  )
  if rep != nil:
    copyMem(rep.bitmapData, buffer.data, buffer.size.x * buffer.size.y * 4)
    let img = NSImage.alloc().initWithSize(NSMakeSize(buffer.size.x.float64, buffer.size.y.float64))
    img.addRepresentation(cast[NSImageRep](rep))
    NSApp.setApplicationIconImage(img)
    rep.release()
    img.release()

  convertPixelsInplace(buffer.data, buffer.size, PixelBufferFormat.rgba_32bit, sourceFormat)

method content*(
  clipboard: ClipboardCocoa, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  autoreleasepool:
    let pasteboard = NSPasteboard.generalPasteboard()
    clipboard.refreshClipboardAvailability(pasteboard)
    let targetType = bestMimeType(clipboard.availableMimeTypes, kind, mimeType)
    if targetType.len == 0:
      return emptyClipboardContent(kind, mimeType)

    let payloads = pasteboard.dataStringsForMimeType(targetType)
    if payloads.len == 0:
      return emptyClipboardContent(kind, targetType)

    case kind
    of ClipboardContentKind.text:
      return ClipboardContent(kind: ClipboardContentKind.text, text: payloads[0])
    of ClipboardContentKind.files:
      return constructClipboardContent(payloads.join("\n"), ClipboardContentKind.files, targetType)
    of ClipboardContentKind.other:
      return ClipboardContent(kind: ClipboardContentKind.other, mimeType: targetType, data: payloads[0])

method `content=`*(clipboard: ClipboardCocoa, content: ClipboardConvertableContent) =
  autoreleasepool:
    let pasteboard = NSPasteboard.generalPasteboard()
    if pasteboard == nil:
      return

    let item = NSPasteboardItem.alloc().init()
    var
      availableKinds: set[ClipboardContentKind]
      availableMimeTypes: seq[string]

    for cv in content.converters:
      let converted = cv.f(content.data, cv.kind, cv.mimeType)
      var targetType = ""
      var serialized = ""

      case converted.kind
      of ClipboardContentKind.text:
        targetType =
          if NSPasteboardTypeString != nil: $NSPasteboardTypeString
          else: "public.utf8-plain-text"
        serialized = converted.text
      of ClipboardContentKind.files:
        targetType = CocoaMimeTextUriList
        serialized = converted.files.mapIt($Uri(scheme: "file", path: it.encodeUrl(usePlus = false))).join("\n")
      of ClipboardContentKind.other:
        targetType = converted.mimeType
        serialized = converted.data

      if targetType.len == 0:
        continue

      let data = stringToNSData(serialized)
      discard item.setData(data, @targetType)
      availableKinds.incl converted.kind
      if converted.kind != ClipboardContentKind.other:
        availableKinds.incl ClipboardContentKind.other
      availableMimeTypes.pushUnique(targetType)

    if availableMimeTypes.len == 0:
      return

    discard pasteboard.clearContents()
    discard pasteboard.writeObjects(arrayWithObjects[NSPasteboardItem](item))
    clipboard.availableKinds = availableKinds
    clipboard.availableMimeTypes = availableMimeTypes

method content*(
  clipboard: ClipboardCocoaDnd, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  let pasteboard = clipboard.activePasteboard
  if pasteboard == nil:
    return emptyClipboardContent(kind, mimeType)

  clipboard.refreshClipboardAvailability(pasteboard)
  let targetType = bestMimeType(clipboard.availableMimeTypes, kind, mimeType)
  if targetType.len == 0:
    return emptyClipboardContent(kind, mimeType)

  let payloads = pasteboard.dataStringsForMimeType(targetType)
  if payloads.len == 0:
    return emptyClipboardContent(kind, targetType)

  case kind
  of ClipboardContentKind.text:
    result = ClipboardContent(kind: ClipboardContentKind.text, text: payloads[0])
  of ClipboardContentKind.files:
    result = constructClipboardContent(payloads.join("\n"), ClipboardContentKind.files, targetType)
  of ClipboardContentKind.other:
    result = ClipboardContent(kind: ClipboardContentKind.other, mimeType: targetType, data: payloads[0])

method `dragStatus=`*(window: WindowCocoa, v: DragStatus) =
  window.lastDragStatus = v

method makeCurrent*(window: WindowCocoaOpengl) =
  window.openglView.openGLContext.makeCurrentContext()

proc swapBuffers*(window: WindowCocoaOpengl) =
  window.openglView.openGLContext.flushBuffer()

proc setOpenglPresentEnabled*(window: WindowCocoaOpengl, enabled: bool) =
  window.openglPresentEnabled = enabled

proc setSoftwarePresentEnabled*(window: WindowCocoaSoftwareRendering, enabled: bool) =
  window.softwarePresentEnabled = enabled

method `vsync=`*(window: WindowCocoaOpengl, v: bool, silent = false) =
  var swapInterval: int32 = if v: 1 else: 0
  window.openglView.openGLContext.setValues(
    swapInterval.addr,
    NSOpenGLContextParameterSwapInterval
  )

proc nativeWindowHandle*(window: WindowCocoa): pointer =
  cast[pointer](window.handle)

proc nativeViewHandle*(window: WindowCocoa): pointer =
  cast[pointer](window.renderingView())

proc setContentViewLayer*(window: WindowCocoa, layerPtr: pointer) =
  let renderingView = window.renderingView()
  renderingView.setWantsLayer(true)
  renderingView.setLayer(cast[CALayer](layerPtr))


proc discardMarkedText(self: NSTextInputContext) {.objc: "discardMarkedText".}

proc applicationHasMarkedText(window: WindowCocoa): bool =
  ## Prefer the application's composition state; fall back to the cached copy.
  if window.eventsHandler.onTextInputState != nil:
    let state = window.eventsHandler.onTextInputState(AnyWindowEvent(window: window))
    if state.valid:
      return state.markedStart >= 0
  not window.markedText.isNil # Do not use ==; NSString overloads it.

proc clearMarkedText(window: WindowCocoa, view: NSView) =
  if window.markedText.isNil: # Do not use ==; NSString overloads it.
    return
  window.markedText.release()
  window.markedText = nil
  let inputContext = view.inputContext
  if inputContext != nil:
    inputContext.discardMarkedText()

proc renderResize(window: WindowCocoa)

proc init =
  if initialized: return
  defer: initialized = true

  template getWindow(this: untyped) =
    let window {.inject.} = windows.findWindow(this)
    if window == nil: return
  
  proc updateSize(window: WindowCocoa) =
    let
      contentView = window.handle.contentView
      frame = contentView.frame
      backing = contentView.convertRectToBacking(frame)
      size = ivec2(backing.size.width.int32, backing.size.height.int32)
    if window.m_size != size:
      window.m_size = size
      if window of WindowCocoaSoftwareRendering:
        window.WindowCocoaSoftwareRendering.resizeSoftwarePixelBuffer(size)
      if window.backdrop.kind != wbkNone:
        window.applyBackdropState()
      window.eventsHandler.pushEvent onResize, ResizeEvent(window: window, size: window.m_size)
      if not window.opened:
        return
      # A resize made by the frame being rendered waits for the next pass.
      if window.m_rendersResizeSynchronously and not window.dispatchingRender:
        window.renderResize()
      else:
        window.redrawRequested = true
  
  proc scaledMousePos(window: WindowCocoa, location: NsPoint): Vec2 =
    let contentView = window.handle.contentView
    if contentView == nil:
      return vec2(location.x.float32, location.y.float32)

    let
      bounds = contentView.bounds
      boundsW = max(1e-6, bounds.size.width)
      boundsH = max(1e-6, bounds.size.height)
      y =
        if contentView.isFlipped():
          location.y.float32
        else:
          (bounds.size.height - location.y).float32
      scaleX = window.m_size.x.float32 / boundsW.float32
      scaleY = window.m_size.y.float32 / boundsH.float32

    vec2(
      location.x.float32 * scaleX,
      y * scaleY
    )

  proc logPopupMouseButton(
      window: WindowCocoa,
      phase: string,
      button: MouseButton,
      pressed: bool,
      location: NsPoint,
      pos: Vec2,
  ) =
    if not window.m_isPopup or button != MouseButton.left:
      return
    echo fmt"[siwin/cocoa popup] {phase}: button={$button} pressed={pressed} raw=({location.x:.1f}, {location.y:.1f}) pos=({pos.x:.1f}, {pos.y:.1f}) size=({window.m_size.x}, {window.m_size.y})"

  proc updateMousePos(window: WindowCocoa, location: NsPoint, kind: MouseMoveKind) =
    window.mouse.pos = scaledMousePos(window, location)
    window.eventsHandler.pushEvent onMouseMove, MouseMoveEvent(window: window, pos: window.mouse.pos, kind: kind)

  proc handleMouseButton(window: WindowCocoa, button: MouseButton, pressed: bool, location: NsPoint) =
    window.mouse.pos = scaledMousePos(window, location)
    window.logPopupMouseButton("mouseButton", button, pressed, location, window.mouse.pos)
    if pressed:
      window.mouse.pressed.incl button
      window.clicking.incl button
    else:
      let nows = getMonoTime()

      window.mouse.pressed.excl button
      if button in window.clicking:
        window.logPopupMouseButton(
          "clickDispatch",
          button,
          pressed,
          location,
          window.mouse.pos,
        )
        window.eventsHandler.pushEvent onClick, ClickEvent(
          window: window, button: button, pos: window.mouse.pos,
          double: (nows - window.lastClickTime[button]).inMilliseconds < 200
        )
        window.clicking.excl button
      
      window.lastClickTime[button] = nows

    window.eventsHandler.pushEvent onMouseButton, MouseButtonEvent(window: window, button: button, pressed: pressed)

  autoreleasepool:
    discard NSApplication.sharedApplication()

    addClass "SiwinAppDelegate", "NSObject", appDelegateClass:
      addMethod "applicationWillFinishLaunching:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        let
          menuBar = NSMenu.alloc().init()
          appMenuItem = NSMenuItem.alloc().init()
        menuBar.addItem(appMenuItem)
        NSApp.setMainMenu(menuBar)

        let
          appMenu = NSMenu.alloc().init()
          processName = NSProcessInfo.processinfo.processName
          quitTitle = @("Quit " & $processName)
          quitMenuitem = NsMenuItem.alloc().initWithTitle(
            quitTitle,
            selector"terminate:",
            @"q"
          )
        appMenu.addItem(quitMenuItem)
        appMenuItem.setSubmenu(appMenu)

      addMethod "applicationDidFinishLaunching:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        NSApp.setPresentationOptions(NSApplicationPresentationDefault)
        NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular)
        NSApp.activateIgnoringOtherApps(true)


    addClass "SiwinWindow", "NSWindow", windowClass:
      addMethod "windowDidResize:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        getWindow(self)
        updateSize window

      addMethod "windowDidMove:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        getWindow(self)
        autoreleasepool:
          window.syncPosFromHandle()
        window.eventsHandler.pushEvent onWindowMove, WindowMoveEvent(window: window, pos: window.m_pos)

      addMethod "canBecomeKeyWindow", proc(self: Id, cmd: Sel): bool {.cdecl.} =
        getWindow(self)
        window.canBecomeKeyWindow

      addMethod "canBecomeMainWindow", proc(self: Id, cmd: Sel): bool {.cdecl.} =
        getWindow(self)
        window.canBecomeMainWindow

      addMethod "windowDidBecomeKey:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        getWindow(self)
        let renderingView = window.renderingView()
        if renderingView != nil:
          discard window.handle.makeFirstResponder(renderingView)
        window.m_focused = true
        window.refreshModifiers()
        window.eventsHandler.pushEvent onStateBoolChanged, StateBoolChangedEvent(
          window: window, value: true, kind: StateBoolChangedEventKind.focus
        )
        updateMousePos window, window.handle.mouseLocationOutsideOfEventStream, MouseMoveKind.enter

      addMethod "windowDidResignKey:", proc(self: Id, cmd: Sel, notification: NsNotification): Id {.cdecl.} =
        getWindow(self)
        updateMousePos window, window.handle.mouseLocationOutsideOfEventStream, MouseMoveKind.leave
        window.releaseAllInput()
        window.m_focused = false
        window.keyboard.modifiers = {}
        window.eventsHandler.pushEvent onStateBoolChanged, StateBoolChangedEvent(
          window: window, value: false, kind: StateBoolChangedEventKind.focus
        )

      addMethod "windowShouldClose:", proc(self: Id, cmd: Sel, notification: NsNotification): bool {.cdecl.} =
        getWindow(self)
        if not window.closeRequestAccepted():
          return false
        if window.closed():
          # The handler already closed the window; its close() emitted onClose.
          return true
        window.eventsHandler.pushEvent onClose, CloseEvent(window: window)
        destruct window
        true


    template addSiwinViewClass(className, superName: string, viewClassRef: untyped, supportsLiveResizePreservation: static bool = false) =
      addClass className, superName, viewClassRef:
        addProtocol "NSTextInputClient"

        when supportsLiveResizePreservation:
          addMethod "preservesContentDuringLiveResize", proc(
            self: Id, cmd: Sel
          ): bool {.cdecl.} =
            getWindow(self)
            window.m_preservesContentDuringLiveResize

          addMethod "setFrameSize:", proc(
            self: Id, cmd: Sel, size: NSSize
          ): Id {.cdecl.} =
            discard callSuper(cast[NSObject](self), cmd, size)
            getWindow(self)
            if not window.m_preservesContentDuringLiveResize:
              return

            let view = cast[NSView](self)
            if not view.inLiveResize():
              return

            var
              rects: array[4, NSRect]
              count: NSInteger
            view.getRectsExposedDuringLiveResize(rects[0].addr, count.addr)
            for i in 0 ..< count:
              view.setNeedsDisplayInRect(rects[i])
        
        addMethod "acceptsFirstResponder", proc(self: Id, cmd: Sel): bool {.cdecl.} =
          true
        
        addMethod "canBecomeKeyView", proc(self: Id, cmd: Sel): bool {.cdecl.} =
          true
        
        addMethod "acceptsFirstMouse:", proc(self: Id, cmd: Sel, event: NsEvent): bool {.cdecl.} =
          true
        
        addMethod "viewDidChangeBackingProperties", proc(self: Id, cmd: Sel): Id {.cdecl.} =
          discard callSuper(cast[NSObject](self), cmd)
          getWindow(self)
          updateSize window
  
        addMethod "updateTrackingAreas", proc(self: Id, cmd: Sel): Id {.cdecl.} =
          getWindow(self)

          # AppKit may re-enter updateTrackingAreas while handling super; guard recursion.
          # TODO(macOS): Move to a winit-style approach where we create one tracking area
          # with NSTrackingInVisibleRect during view setup and avoid this override entirely.
          # That should remove this re-entrancy hazard and reduce tracking-area churn.
          if window.updatingTrackingAreas:
            return
          window.updatingTrackingAreas = true
          defer:
            window.updatingTrackingAreas = false
  
          if window.trackingArea != nil:
            cast[NSView](self).removeTrackingArea(window.trackingArea)
            window.trackingArea.release()
            window.trackingArea = nil
  
          window.trackingArea = NSTrackingArea.alloc().initWithRect(
            NSMakeRect(0, 0, 0, 0),
            NSTrackingMouseEnteredAndExited or NSTrackingMouseMoved or NSTrackingActiveInKeyWindow or
            NSTrackingCursorUpdate or NSTrackingInVisibleRect or NSTrackingAssumeInside,
            self, cast[ID](nil)
          )
  
          cast[NSView](self).addTrackingArea(window.trackingArea)

          callSuper(void, cast[NSObject](self), cmd)
  
        addMethod "draggingEntered:", proc(
          self: Id, cmd: Sel, sender: NSDraggingInfo
        ): NSDragOperation {.cdecl.} =
          getWindow(self)
          if sender == nil:
            return NSDragOperationNone
  
          window.lastDragStatus = DragStatus.rejected
          window.updateDragClipboard(sender.draggingPasteboard)
          updateMousePos(window, sender.draggingLocation, MouseMoveKind.moveWhileDragging)
          dragOperation(window.lastDragStatus)
  
        addMethod "draggingUpdated:", proc(
          self: Id, cmd: Sel, sender: NSDraggingInfo
        ): NSDragOperation {.cdecl.} =
          getWindow(self)
          if sender == nil:
            return NSDragOperationNone
  
          window.updateDragClipboard(sender.draggingPasteboard)
          updateMousePos(window, sender.draggingLocation, MouseMoveKind.moveWhileDragging)
          dragOperation(window.lastDragStatus)
  
        addMethod "draggingExited:", proc(
          self: Id, cmd: Sel, sender: NSDraggingInfo
        ): Id {.cdecl.} =
          getWindow(self)
          window.clearDragClipboard()
          window.lastDragStatus = DragStatus.rejected
  
        addMethod "performDragOperation:", proc(
          self: Id, cmd: Sel, sender: NSDraggingInfo
        ): bool {.cdecl.} =
          getWindow(self)
          if sender != nil:
            window.updateDragClipboard(sender.draggingPasteboard)
          if window.eventsHandler.onDrop != nil:
            window.eventsHandler.onDrop(DropEvent(window: window))
          let accepted = window.lastDragStatus == DragStatus.accepted
          window.clearDragClipboard()
          window.lastDragStatus = DragStatus.rejected
          accepted
  
        addMethod "mouseMoved:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          updateMousePos window, event.locationInWindow, MouseMoveKind.move
  
        addMethod "mouseDragged:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          updateMousePos window, event.locationInWindow, MouseMoveKind.move
        
        addMethod "rightMouseDragged:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          updateMousePos window, event.locationInWindow, MouseMoveKind.move
        
        addMethod "otherMouseDragged:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          updateMousePos window, event.locationInWindow, MouseMoveKind.move
        
        addMethod "scrollWheel:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          var
            deltaX = event.scrollingDeltaX
            deltaY = event.scrollingDeltaY
  
          if event.hasPreciseScrollingDeltas:
            deltaX *= 0.1
            deltaY *= 0.1
  
          if abs(deltaX) > 0 or abs(deltaY) > 0:
            window.eventsHandler.pushEvent onScroll, ScrollEvent(
              window: window, delta: deltaY, deltaX: -deltaX
            )
  
        addMethod "mouseDown:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          window.handleMouseButton(MouseButton.left, true, event.locationInWindow)
  
        addMethod "mouseUp:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          window.handleMouseButton(MouseButton.left, false, event.locationInWindow)
  
        addMethod "rightMouseDown:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          window.handleMouseButton(MouseButton.right, true, event.locationInWindow)
  
        addMethod "rightMouseUp:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          window.handleMouseButton(MouseButton.right, false, event.locationInWindow)
  
        addMethod "otherMouseDown:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          case event.buttonNumber
          of 2: window.handleMouseButton(MouseButton.middle, true, event.locationInWindow)
          of 3: window.handleMouseButton(MouseButton.forward, true, event.locationInWindow)
          of 4: window.handleMouseButton(MouseButton.backward, true, event.locationInWindow)
          else: discard
          
        addMethod "otherMouseUp:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          case event.buttonNumber
          of 2: window.handleMouseButton(MouseButton.middle, false, event.locationInWindow)
          of 3: window.handleMouseButton(MouseButton.forward, false, event.locationInWindow)
          of 4: window.handleMouseButton(MouseButton.backward, false, event.locationInWindow)
          else: discard
  
        addMethod "keyDown:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          let key = event.keyCode.keycodeToKey
          let modifiers = window.updateModifiers(event)
          # While an input method owns marked text it must see navigation,
          # cancellation and commit keys before the application edits the field.
          var routedToInputContext = false
          if not window.markedText.isNil and not window.applicationHasMarkedText(): # Do not use ==; NSString overloads it.
            # The application ended composition itself (focus change, selection
            # reset); a stale copy here would swallow every editing key.
            window.clearMarkedText(cast[NSView](self))
          if not window.markedText.isNil and # Do not use ==; NSString overloads it.
              (modifiers * {ModifierKey.control, ModifierKey.system}).len == 0:
            let inputContext = cast[NSView](self).inputContext
            if inputContext != nil:
              routedToInputContext = true
              window.inputContextIssuedCommand = false
              # AppKit reports a handled event even when the input method
              # declines the key and forwards it through doCommandBySelector:.
              if inputContext.handleEvent(event).bool and
                  not window.inputContextIssuedCommand:
                return nil
          if key != Key.unknown:
            window.keyboard.pressed.incl key
            window.eventsHandler.pushEvent onKey, KeyEvent(
              window: window,
              key: key,
              pressed: true,
              repeated: event.isARepeat.bool,
              modifiers: modifiers,
            )

          # Let key events handle navigation/editing control keys directly;
          # routing them through NSTextInputClient can suppress following key presses.
          let shouldRouteToInputContext = key notin {
            Key.backspace,
            Key.del,
            Key.left,
            Key.right,
            Key.up,
            Key.down,
            Key.home,
            Key.End,
            Key.pageUp,
            Key.pageDown,
            Key.tab,
            Key.enter,
            Key.escape,
          }
          let hasCommandModifier =
            (modifiers * {ModifierKey.control, ModifierKey.system}).len > 0
          if window.eventsHandler.onTextInput != nil and shouldRouteToInputContext and
              not hasCommandModifier and not routedToInputContext:
            var handledByInputContext = false
            let inputContext = cast[NSView](self).inputContext
            if inputContext != nil:
              handledByInputContext = inputContext.handleEvent(event).bool

            # Fallback for view classes where AppKit does not route insertText
            # through NSTextInputClient even though keyDown is delivered.
            if not handledByInputContext and (modifiers * {ModifierKey.control, ModifierKey.alt, ModifierKey.system}).len == 0:
              for r in ($event.characters).runes:
                if r.int >= 32 and r.int notin 0xf700..0xf7ff:
                  window.eventsHandler.pushEvent onTextInput, TextInputEvent(
                    window: window,
                    text: $r,
                    repeated: event.isARepeat.bool,
                  )
  
        addMethod "keyUp:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          let key = event.keyCode.keycodeToKey
          let modifiers = window.updateModifiers(event)
          if key != Key.unknown:
            window.keyboard.pressed.excl key
            window.eventsHandler.pushEvent onKey, KeyEvent(window: window, key: key, pressed: false, repeated: false, modifiers: modifiers)  # todo: handle repeated
  
        addMethod "flagsChanged:", proc(self: Id, cmd: Sel, event: NsEvent): Id {.cdecl.} =
          getWindow(self)
          let key = event.keyCode.keycodeToKey
          let modifiers = window.updateModifiers(event)
          if key != Key.unknown:
            let pressed = currentKeyPressed(event.keyCode)
            if pressed:
              window.keyboard.pressed.incl key
            else:
              window.keyboard.pressed.excl key
            window.eventsHandler.pushEvent onKey, KeyEvent(
              window: window,
              key: key,
              pressed: pressed,
              repeated: false,
              modifiers: modifiers,
            )
  
        addMethod "hasMarkedText", proc(self: Id, cmd: Sel): bool {.cdecl.} =
          getWindow(self)
          not window.markedText.isNil and window.applicationHasMarkedText() # Do not use ==; NSString overloads it.
        
        addMethod "markedRange", proc(self: Id, cmd: Sel): NsRange {.cdecl.} =
          getWindow(self)
          if window.eventsHandler.onTextInputState != nil:
            let state = window.eventsHandler.onTextInputState(AnyWindowEvent(window: window))
            if state.valid:
              if state.markedStart < 0:
                return NSRangeEmpty
              return NSMakeRange(state.markedStart.uint, state.markedLength.uint)
          if not window.markedText.isNil: # Do not use ==; NSString overloads it.
            NSMakeRange(0, window.markedText.length)
          else:
            NSRangeEmpty
  
        addMethod "selectedRange", proc(self: Id, cmd: Sel): NsRange {.cdecl.} =
          getWindow(self)
          if window.eventsHandler.onTextInputState != nil:
            let state = window.eventsHandler.onTextInputState(AnyWindowEvent(window: window))
            if state.valid:
              return NSMakeRange(state.selectedStart.uint, state.selectedLength.uint)
          NSMakeRange(0, 0)
  
        addMethod "setMarkedText:selectedRange:replacementRange:", proc(
          self: Id, cmd: Sel, obj: Id, selectedRange: NsRange, replacementRange: NsRange
        ): Id {.cdecl.} =
          getWindow(self)
          var characters: NSString
          if cast[NSObject](obj).isKindOfClass(NSAttributedString):
            characters = $(cast[NSAttributedString](obj).toNSString())
          else:
            characters = cast[NSString](obj)
  
          if not window.markedText.isNil: # Do not use ==; NSString overloads it.
            window.markedText.release()
  
          window.markedText = NSString.stringWithString(characters).retain()
          window.eventsHandler.pushEvent onTextInput, TextInputEvent(
            window: window,
            text: $characters,
            kind: textInputComposition,
            selectedStart:
              if selectedRange.location == NSNotFound.uint: 0
              else: int(selectedRange.location),
            selectedLength:
              if selectedRange.location == NSNotFound.uint: 0
              else: int(selectedRange.length),
            replacementStart:
              if replacementRange.location == NSNotFound.uint: -1
              else: int(replacementRange.location),
            replacementLength:
              if replacementRange.location == NSNotFound.uint: 0
              else: int(replacementRange.length),
          )
          if characters.length == 0:
            window.markedText.release()
            window.markedText = nil
            window.eventsHandler.pushEvent onTextInput, TextInputEvent(
              window: window, kind: textInputUnmark
            )
  
        addMethod "unmarkText", proc(self: Id, cmd: Sel): Id {.cdecl.} =
          getWindow(self)
          if not window.markedText.isNil: # Do not use ==; NSString overloads it.
            window.markedText.release()
            window.markedText = nil
            window.eventsHandler.pushEvent onTextInput, TextInputEvent(
              window: window, kind: textInputUnmark
            )
  
        addMethod "validAttributesForMarkedText", proc(self: Id, cmd: Sel): NSArrayAbstract {.cdecl.} =
          cast[NSArrayAbstract](nil)
  
        addMethod "attributedSubstringForProposedRange:actualRange:", proc(
          self: Id, cmd: Sel, range: NsRange, actualRange: NsRangePointer
        ): ID {.cdecl.} =
          getWindow(self)
          if window.eventsHandler.onTextInputState != nil:
            let state = window.eventsHandler.onTextInputState(AnyWindowEvent(window: window))
            if state.valid:
              let full = NSAttributedString.attributedStringWithString(state.text.toNSString())
              let start = min(range.location, full.length)
              let length = min(range.length, full.length - start)
              let clipped = NSMakeRange(start, length)
              if actualRange != nil:
                actualRange[] = clipped
              return cast[ID](full.attributedSubstringFromRange(clipped))
        
        addMethod "insertText:replacementRange:", proc(
          self: Id, cmd: Sel, obj: Id, replacementRange: NsRange
        ): Id {.cdecl.} =
          getWindow(self)
          var characters: NSString
          if cast[NSObject](obj).isKindOfClass(NSAttributedString):
            characters = $cast[NSAttributedString](obj).toNSString()
          else:
            characters = cast[NSString](obj)
  
          var range = NSMakeRange(0, characters.length.uint)
          while range.length > 0:
            var
              codepoint: uint32
              usedLength: uint
            discard characters.getBytes(
              codepoint.addr,
              sizeof(codepoint).uint,
              usedLength.addr,
              NSUTF32StringEncoding,
              0.NSStringEncodingConversionOptions,
              range,
              range.addr
            )
            if codepoint >= 0xf700 and codepoint <= 0xf7ff:
              continue
            window.eventsHandler.pushEvent onTextInput, TextInputEvent(window: window, text: $Rune(codepoint))
  
          if not window.markedText.isNil: # Do not use ==; NSString overloads it.
            window.markedText.release()
            window.markedText = nil
  
        addMethod "characterIndexForPoint:", proc(self: Id, cmd: Sel, point: NsPoint): uint {.cdecl.} =
          NSNotFound.uint
  
        addMethod "firstRectForCharacterRange:actualRange:", proc(
          self: Id, cmd: Sel, range: NsRange, actualRange: NsRangePointer
        ): NsRect {.cdecl.} =
          getWindow(self)
          let contentRect = window.handle.contentRectForFrameRect(window.handle.frame)
          if window.eventsHandler.onTextInputState != nil:
            let state = window.eventsHandler.onTextInputState(AnyWindowEvent(window: window))
            if state.valid:
              if actualRange != nil:
                actualRange[] = NSMakeRange(state.selectedStart.uint, 0)
              return NSMakeRect(
                contentRect.origin.x + state.caretX,
                contentRect.origin.y + contentRect.size.height - state.caretY - state.caretHeight,
                state.caretWidth,
                state.caretHeight,
              )
          NSMakeRect(
            contentRect.origin.x + 0,
            contentRect.origin.y + contentRect.size.height - 1 - 0,
            0,
            0
          )
  
        addMethod "doCommandBySelector:", proc(self: Id, cmd: Sel, selector: Sel): Id {.cdecl.} =
          getWindow(self)
          window.inputContextIssuedCommand = true
        
        addMethod "resetCursorRects", proc(self: Id, cmd: Sel): Id {.cdecl.} =
          getWindow(self)
          autoreleasepool:
            case window.m_cursor.kind:
            of builtin:
              discard
            else:
              ## todo
              # let
              #   encodedPng = cursor.image.encodePng()
              #   image = NSImage.alloc().initWithData(NSData.dataWithBytes(
              #     encodedPng[0].unsafeAddr,
              #     encodedPng.len
              #   ))
              #   hotspot = NSMakePoint(
              #     window.state.cursor.hotspot.x.float,
              #     window.state.cursor.hotspot.y.float
              #   )
              #   cursor = NSCursor.alloc().initWithImage(image, hotspot)
              # self.NSView.addCursorRect(self.NSView.bounds, cursor)

    addSiwinViewClass("SiwinViewSoftware", "NSImageView", softwareViewClass)
    addSiwinViewClass("SiwinViewOpenGL", "NSOpenGLView", openglViewClass, true)
    addSiwinViewClass("SiwinViewMetal", "NSView", metalViewClass)

    NSApp.setDelegate(cast[NSObject](appDelegateClass.new))
    NSApp.finishLaunching()


proc sendCocoaEvent(event: NSEvent): bool =
  if event.isWakeEvent():
    consumeCocoaWake()
  elif event.isTimeoutEvent():
    return false
  else:
    NSApp.sendEvent(event)
  true

proc drainCocoaEvents(globals: SiwinGlobalsCocoa, mode: NSRunLoopMode): bool =
  while true:
    let event = NSApp.nextEventMatchingMask(
      NSEventMaskAny,
      NSDate.distantPast,
      mode,
      true,
    )
    if event == nil:
      return
    result = sendCocoaEvent(event) or result

proc drainCocoaEvents(globals: SiwinGlobalsCocoa): bool =
  let trackingMode = cast[NSRunLoopMode](@"NSEventTrackingRunLoopMode")
  let modalMode = cast[NSRunLoopMode](@"NSModalPanelRunLoopMode")
  result = globals.drainCocoaEvents(NSDefaultRunLoopMode)
  result = globals.drainCocoaEvents(trackingMode) or result
  result = globals.drainCocoaEvents(modalMode) or result

method pollEventsImpl(globals: SiwinGlobalsCocoa): bool =
  autoreleasepool:
    result = globals.drainCocoaEvents()

method waitEventsImpl(
  globals: SiwinGlobalsCocoa, timeout: Duration,
): EventWaitResult =
  autoreleasepool:
    if globals.drainCocoaEvents():
      return eventActivity

    if timeout != Duration.high and timeout.inNanoseconds <= 0:
      return eventTimeout

    let timeoutGeneration =
      if timeout == Duration.high: 0'i64
      else: scheduleCocoaTimeout(timeout)

    while true:
      let event = NSApp.nextEventMatchingMask(
        NSEventMaskAny,
        NSDate.distantFuture,
        NSDefaultRunLoopMode,
        true,
      )
      if event == nil:
        continue
      if event.isTimeoutEvent() and
          event.data2.int64 == timeoutGeneration:
        return eventTimeout
      if sendCocoaEvent(event):
        discard globals.drainCocoaEvents()
        return eventActivity

method firstStep*(window: WindowCocoa, makeVisible = true) =
  if makeVisible:
    window.visible = true
    # Flush immediate pending events so each newly-shown window is realized
    # before the next one is created/shown.
    autoreleasepool:
      while true:
        let event = NSApp.nextEventMatchingMask(
          NSEventMaskAny,
          NSDate.distantPast,
          NSDefaultRunLoopMode,
          true
        )
        if event == nil:
          break
        if event.isWakeEvent():
          consumeCocoaWake()
        else:
          NSApp.sendEvent(event)
    window.syncPosFromHandle()
    # Ensure all visible windows are present in the initial z-order. Without
    # this, some macOS setups only show the most recently shown window until
    # the user cycles windows manually.
    for w in windows:
      if w != nil and w.handle != nil and w.m_visible:
        w.handle.orderFront(cast[ID](nil))
    if window.canBecomeKeyWindow:
      window.handle.makeKeyAndOrderFront(cast[ID](nil))
  window.lastTickTime = getMonoTime()


method frameWaker*(window: WindowCocoa): EventLoopWaker =
  eventLoopWaker(legacyGlobals())

proc renderFrame(window: WindowCocoa, resize = false) =
  let software = window of WindowCocoaSoftwareRendering and
    window.WindowCocoaSoftwareRendering.softwarePresentEnabled
  if software and window.redrawRequested:
    window.WindowCocoaSoftwareRendering.resizeSoftwarePixelBuffer(window.m_size)
  if window.serviceRender(resize):
    if software:
      window.WindowCocoaSoftwareRendering.presentSoftwarePixelBuffer()
    elif window of WindowCocoaOpengl and window.WindowCocoaOpengl.openglPresentEnabled:
      window.WindowCocoaOpengl.swapBuffers()

method `rendersResizeSynchronously=`*(window: WindowCocoa, v: bool) =
  window.m_rendersResizeSynchronously = v

proc renderResize(window: WindowCocoa) =
  ## Renders inside AppKit's resize step. AppKit commits the new window size
  ## after this returns, in the same Core Animation transaction as anything
  ## the frame presents with it.
  window.redrawRequested = true
  let usesOpenGl =
    window of WindowCocoaOpengl and window.WindowCocoaOpengl.openglPresentEnabled
  let previousContext = if usesOpenGl: CGLGetCurrentContext() else: nil
  if previousContext != nil:
    discard CGLRetainContext(previousContext)
  defer:
    if usesOpenGl:
      discard CGLSetCurrentContext(previousContext)
      if previousContext != nil:
        CGLReleaseContext(previousContext)
  if usesOpenGl:
    window.WindowCocoaOpengl.makeCurrent()
  window.renderFrame(resize = true)

method serviceWindow*(window: WindowCocoa) =
  window.refreshModifiers()

  let now = getMonoTime()
  window.eventsHandler.pushEvent onTick, TickEvent(
    window: window,
    deltaTime: now - window.lastTickTime,
  )
  window.lastTickTime = now
  
  if window.opened and not window.dispatchingRender and
      (window.redrawRequested or window.hasRenderFrame()):
    window.renderFrame()

method serviceWindow*(window: WindowCocoaOpengl) =
  if window.openglPresentEnabled:
    window.makeCurrent()
  procCall window.WindowCocoa.serviceWindow()

method step*(window: WindowCocoa) =
  ## Compatibility path: retain the old short global wait followed by one window tick.
  let globals = legacyGlobals()
  discard globals.waitEvents(initDuration(milliseconds = 1))
  window.serviceWindow()

method pixelBuffer*(window: WindowCocoaSoftwareRendering): PixelBuffer =
  if window.softwareRep == nil:
    window.resizeSoftwarePixelBuffer(window.m_size)
  result = PixelBuffer(
    data: (if window.softwareRep == nil: nil else: window.softwareRep.bitmapData),
    size: window.m_size,
    format: PixelBufferFormat.rgbx_32bit,
  )


proc newSoftwareRenderingWindowCocoa*(
  size = ivec2(1280, 720),
  title = "",
  screen = defaultScreenCocoa(),
  resizable = true,
  fullscreen = false,
  frameless = false,
  transparent = false,
): WindowCocoaSoftwareRendering =
  new result
  result.initWindowCocoaSoftwareRendering(size, screen, fullscreen, frameless, transparent)
  result.title = title
  if not resizable: result.resizable = false

proc newPopupWindowCocoa*(
    parent: WindowCocoa, placement: PopupPlacement, transparent = false, grab = true
): WindowCocoaSoftwareRendering =
  if parent == nil:
    raise ValueError.newException("Popup windows require a parent window")
  result = newSoftwareRenderingWindowCocoa(
    size = placement.popupSize(),
    title = "",
    screen = defaultScreenCocoa(),
    resizable = false,
    fullscreen = false,
    frameless = true,
    transparent = transparent,
  )
  result.initPopupState(parent, placement, grab)
  result.placement = placement
  # Interactive popups need to accept focus to receive full mouse/key input.
  result.canBecomeKeyWindow = true
  result.canBecomeMainWindow = false


proc newOpenglWindowCocoa*(
  size = ivec2(1280, 720),
  title = "",
  screen = defaultScreenCocoa(),
  resizable = true,
  fullscreen = false,
  frameless = false,
  transparent = false,
  vsync = false,
  msaa = 0'i32,
): WindowCocoaOpengl =
  new result
  result.initWindowCocoaOpengl(size, screen, fullscreen, frameless, transparent, vsync, msaa)
  result.title = title
  if not resizable: result.resizable = false

proc newMetalWindowCocoa*(
  size = ivec2(1280, 720),
  title = "",
  screen = defaultScreenCocoa(),
  resizable = true,
  fullscreen = false,
  frameless = false,
  transparent = false,
): WindowCocoaMetal =
  new result
  result.initWindowCocoaMetal(size, screen, fullscreen, frameless, transparent)
  result.title = title
  if not resizable: result.resizable = false
