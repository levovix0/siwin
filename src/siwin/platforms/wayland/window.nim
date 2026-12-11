import std/[times, monotimes, importutils, strformat, options, tables, os, uri, sequtils, strutils, math]
from std/posix import pipe, close, write, read
import pkg/[vmath]
import ../../[colorutils, siwindefs]
import ../any/[window, clipboards]
import ../any/[windowUtils]
import ./[libwayland, protocol, siwinGlobals, sharedBuffer, bitfields, xkb, libdecor, cursors]

{.experimental: "overloadableEnums".}

privateAccess Window

when siwin_use_pure_enums:
  {.pragma: siwin_enum, pure.}
else:
  {.pragma: siwin_enum.}

type
  LayerSurfaceLayer* {.siwin_enum.} = enum
    lslBackground
    lslBottom
    lslTop
    lslOverlay

  LayerSurfaceAnchor* {.siwin_enum.} = enum
    lsaTop
    lsaBottom
    lsaLeft
    lsaRight

  LayerSurfaceKeyboardMode* {.siwin_enum.} = enum
    lskNone
    lskExclusive
    lskOnDemand

  LayerSurfaceMargins* = object
    top*: int32
    right*: int32
    bottom*: int32
    left*: int32

  LayerSurfaceConfig* = object
    layer*: LayerSurfaceLayer
    anchors*: set[LayerSurfaceAnchor]
    margins*: LayerSurfaceMargins
    exclusiveZone*: int32
    keyboardMode*: LayerSurfaceKeyboardMode
    namespace*: string

  ScreenWayland* = ref object of Screen
    id: cint
    output: Wl_output

  WindowWaylandKind* {.pure.} = enum
    XdgSurface
    PopupSurface
    LayerSurface
  
  WindowWayland* = ref WindowWaylandObj
  WindowWaylandObj* = object of Window
    globals: SiwinGlobalsWayland
    screen: ScreenWayland
    surface: Wl_surface
    xdgSurface: Xdg_surface
    xdgToplevel: Xdg_toplevel
    xdgPopup: Xdg_popup

    serverDecoration: Zxdg_toplevel_decoration_v1
      # will be nil if compositor doesn't support this protocol

    plasmaSurface: Org_kde_plasma_surface
      # will be nil if compositor doesn't support this protocol

    blur: Org_kde_kwin_blur
      # will be nil unless backdrop blur is active
    
    layerShellSurface: Zwlr_layer_surface_v1
      # will be nil if compositor doesn't support this protocol (eg. GNOME)
    
    idleInhibitor: Zwp_idle_inhibitor_v1

    libdecorFrame: LibdecorFrame
    libdecorFrameIface: LibdecorFrameInterface
    useLibdecor: bool
      # not replaceable with `libdecorFrame != nil` because libdecorFrame
      # is set to nil in release(), after which the window state is undefined
    closeRequested: bool
      # libdecor asked to close from inside its pointer handler, and commits the
      # frame after that: the window is released at the next service tick

    layer: Layer
    namespace: string

    lastClickTime: Duration
    doubleClickHandled: bool

    lastMouseButtonEventSerial: uint32
    enterSerial: uint32
    kind: WindowWaylandKind ## Is this a normal window or is it a layer shell surface?

    lastPressedKey: Key
    lastPressedRawKeycode: uint32
    lastPressedRawKeyDown: bool
    lastTextEntered: string
    lastPressedKeyTime: MonoTime
    lastKeyRepeatedTime: MonoTime
    initialConfigureReceived: bool
    configurePending: bool
    resizeRenderPending: bool
    initialResizeEventSent: bool
      ## resizes happening before `firstStep` (initial configure, scale changes)
      ## only update the window silently, so the first delivered ResizeEvent
      ## always has `initial = true`, matching X11/WinAPI behavior
    bufferScaleFactor: int32
    fractionalScaleFactor: float32
    popupRepositionToken: uint32
    releasing: bool
      ## Teardown has started; configure events no longer resize the window.
    waylandReleased: bool
    closeEventSent: bool
    viewport: Wp_viewport
    fractionalScaleObj: Wp_fractional_scale_v1
    toplevelIcon: Xdg_toplevel_icon_v1
    toplevelIconBuffers: seq[SharedBuffer]

    imageCursorBuffer: SharedBuffer
    imageCursorBufferSize: IVec2
    imageCursorSurface: Wl_surface
      # cursor surface to show ImageCursor through wl_pointer.set_cursor
    themeCursor: CursorWayland
      # default cursor loaded from the system XCursor theme,
      # used when compositor doesn't support wp_cursor_shape_manager_v1
  
  ClipboardWayland* = ref object of Clipboard
    globals: SiwinGlobalsWayland
    userContent: ClipboardConvertableContent
    dataSource: Wl_data_source
  
  ClipboardWaylandDnd* = ref object of Clipboard
    globals: SiwinGlobalsWayland


  WindowWaylandSoftwareRendering* = ref WindowWaylandSoftwareRenderingObj
  WindowWaylandSoftwareRenderingObj* = object of WindowWayland
    buffer: SharedBuffer
    oldBuffer: SharedBuffer
    softwarePresentEnabled*: bool


proc waylandKeyToKey(keycode: uint32): Key =
  case global_xkb_state_unmodified.xkb_state_key_get_one_sym(keycode + 8)
  of XKB_KEY_shiftL:       Key.lshift
  of XKB_KEY_shiftR:       Key.rshift
  of XKB_KEY_controlL:     Key.lcontrol
  of XKB_KEY_controlR:     Key.rcontrol
  of XKB_KEY_altL:         Key.lalt
  of XKB_KEY_altR:         Key.ralt
  of XKB_KEY_superL:       Key.lsystem
  of XKB_KEY_superR:       Key.rsystem
  of XKB_KEY_menu:         Key.menu
  of XKB_KEY_escape:       Key.escape
  of XKB_KEY_semicolon:    Key.semicolon
  of XKB_KEY_slash:        Key.slash
  of XKB_KEY_equal:        Key.equal
  of XKB_KEY_minus:        Key.minus
  of XKB_KEY_bracketleft:  Key.lbracket
  of XKB_KEY_bracketright: Key.rbracket
  of XKB_KEY_comma:        Key.comma
  of XKB_KEY_period:       Key.dot
  of XKB_KEY_apostrophe:   Key.quote
  of XKB_KEY_backslash:    Key.backslash
  of XKB_KEY_grave:        Key.tilde
  of XKB_KEY_space:        Key.space
  of XKB_KEY_return:       Key.enter
  of XKB_KEY_kpEnter:      Key.enter
  of XKB_KEY_backspace:    Key.backspace
  of XKB_KEY_tab:          Key.tab
  of XKB_KEY_prior:        Key.page_up
  of XKB_KEY_next:         Key.page_down
  of XKB_KEY_end:          Key.End
  of XKB_KEY_home:         Key.home
  of XKB_KEY_insert:       Key.insert
  of XKB_KEY_delete:       Key.del
  of XKB_KEY_kpAdd:        Key.add
  of XKB_KEY_kpSubtract:   Key.subtract
  of XKB_KEY_kpMultiply:   Key.multiply
  of XKB_KEY_kpDivide:     Key.divide
  of XKB_KEY_capsLock:     Key.capsLock
  of XKB_KEY_numLock:      Key.numLock
  of XKB_KEY_scrollLock:   Key.scrollLock
  of XKB_KEY_print:        Key.printScreen
  of XKB_KEY_kpSeparator:  Key.npadDot
  of XKB_KEY_pause:        Key.pause
  of XKB_KEY_f1:           Key.f1
  of XKB_KEY_f2:           Key.f2
  of XKB_KEY_f3:           Key.f3
  of XKB_KEY_f4:           Key.f4
  of XKB_KEY_f5:           Key.f5
  of XKB_KEY_f6:           Key.f6
  of XKB_KEY_f7:           Key.f7
  of XKB_KEY_f8:           Key.f8
  of XKB_KEY_f9:           Key.f9
  of XKB_KEY_f10:          Key.f10
  of XKB_KEY_f11:          Key.f11
  of XKB_KEY_f12:          Key.f12
  of XKB_KEY_f13:          Key.f13
  of XKB_KEY_f14:          Key.f14
  of XKB_KEY_f15:          Key.f15
  of XKB_KEY_left:         Key.left
  of XKB_KEY_right:        Key.right
  of XKB_KEY_up:           Key.up
  of XKB_KEY_down:         Key.down
  of XKB_KEY_kpInsert:     Key.npad0
  of XKB_KEY_kpEnd:        Key.npad1
  of XKB_KEY_kpDown:       Key.npad2
  of XKB_KEY_kpPagedown:   Key.npad3
  of XKB_KEY_kpLeft:       Key.npad4
  of XKB_KEY_kpBegin:      Key.npad5
  of XKB_KEY_kpRight:      Key.npad6
  of XKB_KEY_kpHome:       Key.npad7
  of XKB_KEY_kpUp:         Key.npad8
  of XKB_KEY_kpPageup:     Key.npad9
  of XKB_KEY_a:            Key.a
  of XKB_KEY_b:            Key.b
  of XKB_KEY_c:            Key.c
  of XKB_KEY_d:            Key.d
  of XKB_KEY_e:            Key.e
  of XKB_KEY_f:            Key.f
  of XKB_KEY_g:            Key.g
  of XKB_KEY_h:            Key.h
  of XKB_KEY_i:            Key.i
  of XKB_KEY_j:            Key.j
  of XKB_KEY_k:            Key.k
  of XKB_KEY_l:            Key.l
  of XKB_KEY_m:            Key.m
  of XKB_KEY_n:            Key.n
  of XKB_KEY_o:            Key.o
  of XKB_KEY_p:            Key.p
  of XKB_KEY_q:            Key.q
  of XKB_KEY_r:            Key.r
  of XKB_KEY_s:            Key.s
  of XKB_KEY_t:            Key.t
  of XKB_KEY_u:            Key.u
  of XKB_KEY_v:            Key.v
  of XKB_KEY_w:            Key.w
  of XKB_KEY_x:            Key.x
  of XKB_KEY_y:            Key.y
  of XKB_KEY_z:            Key.z
  of XKB_KEY_0:            Key.n0
  of XKB_KEY_1:            Key.n1
  of XKB_KEY_2:            Key.n2
  of XKB_KEY_3:            Key.n3
  of XKB_KEY_4:            Key.n4
  of XKB_KEY_5:            Key.n5
  of XKB_KEY_6:            Key.n6
  of XKB_KEY_7:            Key.n7
  of XKB_KEY_8:            Key.n8
  of XKB_KEY_9:            Key.n9
  of XKB_KEY_ISO_Level3_Shift:  Key.level3_shift
  of XKB_KEY_ISO_Level5_Shift:  Key.level5_shift
  else:               Key.unknown

proc waylandKeyToString(keycode: uint32): string =
  result = newStringOfCap(8)
  result.setLen 1
  result.setLen global_xkb_state.xkb_state_key_get_utf8(keycode + 8, cast[cstring](result[0].addr), 7)

proc modifiersFromPressedKeys(keys: set[Key]): set[ModifierKey] =
  if (keys * {Key.lshift, Key.rshift}).len != 0:
    result.incl ModifierKey.shift
  if (keys * {Key.lcontrol, Key.rcontrol}).len != 0:
    result.incl ModifierKey.control
  if (keys * {Key.lalt, Key.ralt, Key.level3_shift, Key.level5_shift}).len != 0:
    result.incl ModifierKey.alt
  if (keys * {Key.lsystem, Key.rsystem}).len != 0:
    result.incl ModifierKey.system

proc refreshKeyboardModifiers(window: WindowWayland) =
  var modifiers = modifiersFromPressedKeys(window.keyboard.pressed)
  if global_xkb_state != nil:
    if global_xkb_state.xkb_state_mod_name_is_active("Shift".cstring, XKB_STATE_MODS_EFFECTIVE) != 0:
      modifiers.incl ModifierKey.shift
    if global_xkb_state.xkb_state_mod_name_is_active("Control".cstring, XKB_STATE_MODS_EFFECTIVE) != 0:
      modifiers.incl ModifierKey.control
    if (
      global_xkb_state.xkb_state_mod_name_is_active("Mod1".cstring, XKB_STATE_MODS_EFFECTIVE) != 0 or
      global_xkb_state.xkb_state_mod_name_is_active("Alt".cstring, XKB_STATE_MODS_EFFECTIVE) != 0
    ):
      modifiers.incl ModifierKey.alt
    if (
      global_xkb_state.xkb_state_mod_name_is_active("Mod4".cstring, XKB_STATE_MODS_EFFECTIVE) != 0 or
      global_xkb_state.xkb_state_mod_name_is_active("Super".cstring, XKB_STATE_MODS_EFFECTIVE) != 0
    ):
      modifiers.incl ModifierKey.system
    if global_xkb_state.xkb_state_mod_name_is_active("Lock".cstring, XKB_STATE_MODS_EFFECTIVE) != 0:
      modifiers.incl ModifierKey.capsLock
    if (
      global_xkb_state.xkb_state_mod_name_is_active("NumLock".cstring, XKB_STATE_MODS_EFFECTIVE) != 0 or
      global_xkb_state.xkb_state_mod_name_is_active("Mod2".cstring, XKB_STATE_MODS_EFFECTIVE) != 0
    ):
      modifiers.incl ModifierKey.numLock
  window.keyboard.modifiers = modifiers


method swapBuffers(window: WindowWayland) {.base.} = discard

proc screenCountWayland*(globals: SiwinGlobalsWayland): int32 =
  globals.outputs.len.int32

proc screenWayland*(globals: SiwinGlobalsWayland, number: int32): ScreenWayland =
  new result
  if number notin 0..<globals.screenCountWayland(): raise IndexDefect.newException(&"screen {number} doesn't exist")
  result.id = number.cint
  result.output = globals.outputs[number].output

proc defaultScreenWayland*(globals: SiwinGlobalsWayland): ScreenWayland =
  if globals.outputs.len == 0:
    ScreenWayland(id: -1.cint)
  else:
    ScreenWayland(id: 0.cint, output: globals.outputs[0].output)

method number*(screen: ScreenWayland): int32 = screen.id

method width*(screen: ScreenWayland): int32 = 1920  # todo
method height*(screen: ScreenWayland): int32 = 1080  # todo


method release*(window: WindowWayland) {.base, raises: [].}

proc clearToplevelIconResources(window: WindowWayland) =
  if window.toplevelIcon != nil:
    try:
      destroy window.toplevelIcon
    except:
      discard
    window.toplevelIcon = typeof(window.toplevelIcon).default

  for buffer in window.toplevelIconBuffers.mitems:
    if buffer == nil:
      continue
    try:
      release buffer
    except:
      discard
    buffer = nil
  window.toplevelIconBuffers = @[]


proc `=destroy`(window: WindowWaylandObj) {.siwin_destructor.} =
  release cast[WindowWayland](window.addr)

  for x in window.fields:
    when compiles(`=destroy`(x)):
      try:
        `=destroy`(x)
      except: discard


proc `=trace`(x: var WindowWaylandSoftwareRenderingObj, env: pointer) =
  #? for some reason, without this, nim produces invalid C code for =trace implementation
  `=trace`(cast[ptr WindowWaylandObj](x.addr)[], env)


proc `=destroy`(window: WindowWaylandSoftwareRenderingObj) {.siwin_destructor.} =
  release cast[WindowWaylandSoftwareRendering](window.addr)

  for x in window.fields:
    when compiles(`=destroy`(x)):
      try:
        `=destroy`(x)
      except: discard


method release(window: WindowWayland) {.base, raises: [].} =
  ## destroy wayland part of window
  template destroy(x, f) =
    if x != typeof(x).default:
      f x
      x = typeof(x).default

  if window == nil or window.waylandReleased:
    return
  window.waylandReleased = true
  window.releasing = true

  if window.globals != nil and window.globals.repeatWakeWindow == window:
    window.globals.repeatWakeDeadline = MonoTime.default
    window.globals.repeatWakeWindow = nil

  if window.surface != nil:
    if window.globals.associatedWindows_queueRemove_insteadOf_removingInstantly:
      window.globals.associatedWindows_removeQueue.add window.surface.proxy.raw.id
    else:
      window.globals.associatedWindows.del window.surface.proxy.raw.id

  try:
    clearToplevelIconResources(window)
    destroy window.blur, release
    destroy window.idleInhibitor, destroy
    destroy window.layerShellSurface, destroy
    destroy window.xdgPopup, destroy
    destroy window.fractionalScaleObj, destroy
    destroy window.viewport, destroy
    destroy window.plasmaSurface, destroy
    destroy window.serverDecoration, destroy
    destroy window.imageCursorSurface, destroy
    window.imageCursorBuffer = nil
    if window.themeCursor != nil:
      destroy window.themeCursor.surface, destroy
      window.themeCursor = nil
    if window.useLibdecor:
      if window.libdecorFrame != nil:
        libdecor_frame_unref(window.libdecorFrame)
        window.libdecorFrame = nil
        GC_unref(window)
    else:
      destroy window.xdgToplevel, destroy
      destroy window.xdgSurface, destroy
    destroy window.surface, destroy
  except:
    discard


proc removeQueuedAssociatedWindows(globals: SiwinGlobalsWayland) =
  for id in globals.associatedWindows_removeQueue:
    globals.associatedWindows.del id
  globals.associatedWindows_removeQueue = @[]


method release(window: WindowWaylandSoftwareRendering) =
  ## destroy wayland part of window
  if window == nil or window.waylandReleased:
    return
  # Destroying a buffer pool round-trips to the compositor, which can dispatch
  # a pending configure; it must not resize into the buffers being released.
  window.releasing = true

  try:
    if window.buffer != nil:
      release window.buffer
      window.buffer = nil  # should call destructor
    
    if window.oldBuffer != nil:
      release window.oldBuffer
      window.oldBuffer = nil
  except: discard

  procCall window.WindowWayland.release()


proc pushEvent[T](event: proc(e: T), args: T) =
  if event != nil: event(args)

proc pushCloseEvent(window: WindowWayland) =
  if window.closeEventSent:
    return
  window.closeEventSent = true
  window.eventsHandler.onClose.pushEvent CloseEvent(window: window)

proc hasFractionalScaling(window: WindowWayland): bool {.inline.} =
  window.fractionalScaleFactor > 0'f32 and window.viewport != typeof(window.viewport).default

proc effectiveUiScale(window: WindowWayland): float32 {.inline.} =
  if window.hasFractionalScaling():
    window.fractionalScaleFactor
  elif window.bufferScaleFactor > 0:
    window.bufferScaleFactor.float32
  else:
    1'f32

proc bufferScale(window: WindowWayland): int32 {.inline.} =
  if window.hasFractionalScaling():
    1'i32
  elif window.bufferScaleFactor > 0:
    window.bufferScaleFactor
  else:
    max(1'i32, ceil(window.effectiveUiScale()).int32)

proc scaledBufferLength(logical: int32; uiScale: float32): int32 {.inline.} =
  max(1'i32, ((logical.float32 * uiScale) + 0.5'f32).int32)

proc bufferSize*(window: WindowWayland, logicalSize: IVec2): IVec2 {.inline.} =
  let scale = window.effectiveUiScale()
  ivec2(scaledBufferLength(logicalSize.x, scale), scaledBufferLength(logicalSize.y, scale))

proc reportedCoord(window: WindowWayland; logical: int32): int32 {.inline.} =
  let scale = window.effectiveUiScale()
  if scale <= 1'f32:
    logical
  else:
    round(logical.float32 * scale).int32

proc reportedPos(window: WindowWayland; logicalPos: IVec2): IVec2 {.inline.} =
  ivec2(window.reportedCoord(logicalPos.x), window.reportedCoord(logicalPos.y))

proc toLogicalLength(window: WindowWayland; backing: float32): float32 {.inline.} =
  let scale = window.effectiveUiScale()
  if scale <= 1'f32:
    backing
  else:
    backing / scale

proc toLogicalLength(window: WindowWayland; backing: int32): int32 {.inline.} =
  max(1'i32, (window.toLogicalLength(backing.float32) + 0.5'f32).int32)

proc toLogicalCoord(window: WindowWayland; backing: int32): int32 {.inline.} =
  if window == nil:
    backing
  else:
    round(window.toLogicalLength(backing.float32)).int32

proc toLogicalSize(window: WindowWayland; backing: int32): int32 {.inline.} =
  if backing <= 0:
    backing
  elif window == nil:
    backing
  else:
    max(1'i32, round(window.toLogicalLength(backing.float32)).int32)

proc toLogicalSize(window: WindowWayland; backing: IVec2): IVec2 {.inline.} =
  ivec2(window.toLogicalSize(backing.x), window.toLogicalSize(backing.y))

proc reportedPointerPos(window: WindowWayland, surfaceX, surfaceY: float32): Vec2 {.inline.} =
  let scale = window.effectiveUiScale()
  if scale <= 1'f32:
    vec2(surfaceX, surfaceY)
  else:
    vec2(surfaceX * scale, surfaceY * scale)

method uiScale*(window: WindowWayland): float32 =
  window.effectiveUiScale()

method reportedSize*(window: WindowWayland): IVec2 =
  window.bufferSize(window.m_size)


method close*(window: WindowWayland) =
  window.m_closed = true
  window.pushCloseEvent()
  release window

method visualCapabilities*(window: WindowWayland): set[WindowVisualCapability] =
  if window.globals != nil and window.globals.blurManager != nil:
    result.incl wvcBackdropBlur
    result.incl wvcBackdropBlurRegion

proc clearWaylandBackdrop(window: WindowWayland) =
  if window.blur != nil:
    window.blur.release()
    window.blur = typeof(window.blur).default
  if window.globals != nil and window.globals.blurManager != nil and window.surface != nil:
    window.globals.blurManager.unset(window.surface)

method trySetBackdrop*(window: WindowWayland, config: WindowBackdropConfig): bool =
  if config.kind == wbkNone:
    window.clearWaylandBackdrop()
    window.m_backdrop = WindowBackdropConfig(kind: wbkNone)
    return true

  if not window.transparent or config.kind != wbkBlur or
      wvcBackdropBlur notin window.visualCapabilities:
    return false
  for region in config.regions:
    if region.size.x <= 0 or region.size.y <= 0:
      return false

  window.clearWaylandBackdrop()
  let
    blur = window.globals.blurManager.create(window.surface)
    blurRegion = window.globals.compositor.create_region()
  for region in config.regions:
    let
      pos = ivec2(
        window.toLogicalCoord(region.pos.x),
        window.toLogicalCoord(region.pos.y),
      )
      size = window.toLogicalSize(region.size)
    blurRegion.add(pos.x, pos.y, size.x, size.y)
  blur.set_region(blurRegion)
  blur.commit()
  blurRegion.destroy()

  window.blur = blur
  window.m_backdrop = config
  true


proc initClipboardsIfNeeded(globals: SiwinGlobalsWayland) =
  if globals.primaryClipboard == nil:
    globals.primaryClipboard = ClipboardWayland(globals: globals)
  if globals.selectionClipboard == nil:
    globals.selectionClipboard = ClipboardWayland(globals: globals)
  if globals.dragndropClipboard == nil:
    globals.dragndropClipboard = ClipboardWaylandDnd(globals: globals)


proc basicInitWindow*(window: WindowWayland; size: IVec2; screen: ScreenWayland) =
  window.m_size = size
  window.screen = screen
  window.m_focused = false
  window.m_resizable = true
  window.m_frameless = true
  window.bufferScaleFactor = 1'i32
  window.fractionalScaleFactor = 0'f32

  window.globals.initClipboardsIfNeeded()

  window.m_clipboard = window.globals.primaryClipboard
  window.m_selectionClipboard = window.globals.selectionClipboard
  window.m_dragndropClipboard = window.globals.dragndropClipboard


method doResize*(window: WindowWayland, size: IVec2) {.base.} =
  if window.releasing:
    return
  window.m_size = size

  if window.viewport != typeof(window.viewport).default:
    window.viewport.set_destination(size.x, size.y)

  if not window.m_transparent:
    let opaqueRegion = window.globals.compositor.create_region
    opaqueRegion.add(0, 0, window.m_size.x, window.m_size.y)
    window.surface.set_opaque_region(opaqueRegion)
    destroy opaqueRegion


method doResize*(window: WindowWaylandSoftwareRendering, size: IVec2) =
  if window.releasing:
    return
  procCall window.WindowWayland.doResize(size)
  let scaledSize = window.bufferSize(size)

  if window.buffer != nil and window.buffer.locked:
    swap window.buffer, window.oldBuffer

  if window.buffer == nil:
    window.buffer = window.globals.create(window.globals.shm, scaledSize, (if window.m_transparent: argb8888 else: xrgb8888), bufferCount = 2)
  else:
    try:
      window.buffer.resize(scaledSize)
    except OSError:
      # Some environments fail memfile remap during early fractional-scale negotiation.
      # Recreate the shared buffer so we can continue without aborting the process.
      window.buffer = window.globals.create(
        window.globals.shm,
        scaledSize,
        (if window.m_transparent: argb8888 else: xrgb8888),
        bufferCount = 2,
      )

  # no need to attach buffer yet


proc setFrameless(window: WindowWayland, v: bool)

# libdecor/xdg abstraction, prefixed with toplevel

proc toplevelForIcon(window: WindowWayland): Xdg_toplevel =
  if window.kind != WindowWaylandKind.XdgSurface:
    return typeof(result).default

  if not window.useLibdecor:
    return window.xdgToplevel

  if window.xdgToplevel != nil:
    return window.xdgToplevel

  if libdecor_frame_get_xdg_toplevel == nil or window.libdecorFrame == nil:
    return typeof(result).default

  let rawToplevel = libdecor_frame_get_xdg_toplevel(window.libdecorFrame)
  if rawToplevel == nil:
    return typeof(result).default

  window.xdgToplevel = Xdg_toplevel(proxy: Wl_proxy(raw: cast[ptr Wl_object](rawToplevel)))
  window.xdgToplevel

proc toplevelSetTitle(window: WindowWayland, title: string) =
  if window.useLibdecor:
    libdecor_frame_set_title(window.libdecorFrame, title.cstring)
  else:
    window.xdgToplevel.set_title(title)

proc toplevelSetAppId(window: WindowWayland, appId: string) =
  if window.useLibdecor:
    libdecor_frame_set_app_id(window.libdecorFrame, appId.cstring)
  else:
    window.xdgToplevel.set_app_id(appId)

proc toplevelSetMinSize(window: WindowWayland, x, y: int32) =
  if window.useLibdecor:
    libdecor_frame_set_min_content_size(window.libdecorFrame, x.cint, y.cint)
  else:
    window.xdgToplevel.set_min_size(x, y)

proc toplevelSetMaxSize(window: WindowWayland, x, y: int32) =
  if window.useLibdecor:
    libdecor_frame_set_max_content_size(window.libdecorFrame, x.cint, y.cint)
  else:
    window.xdgToplevel.set_max_size(x, y)

proc toplevelSetFullscreen(window: WindowWayland, v: bool) =
  if window.useLibdecor:
    if v: libdecor_frame_set_fullscreen(window.libdecorFrame, nil)
    else: libdecor_frame_unset_fullscreen(window.libdecorFrame)
  else:
    if v:
      if window.m_frameless: window.setFrameless(true)
      window.xdgToplevel.set_fullscreen(Wl_output(proxy: Wl_proxy(raw: nil)))
    else:
      window.xdgToplevel.unset_fullscreen()
      if not window.m_frameless: window.setFrameless(false)

proc toplevelSetMaximized(window: WindowWayland, v: bool) =
  if window.useLibdecor:
    if v: libdecor_frame_set_maximized(window.libdecorFrame)
    else: libdecor_frame_unset_maximized(window.libdecorFrame)
  else:
    if v: window.xdgToplevel.set_maximized()
    else: window.xdgToplevel.unsetMaximized()

proc toplevelSetMinimized(window: WindowWayland) =
  if window.useLibdecor:
    libdecor_frame_set_minimized(window.libdecorFrame)
  else:
    window.xdgToplevel.set_minimized()

proc toplevelMove(window: WindowWayland, serial: uint32) =
  if window.useLibdecor:
    libdecor_frame_move(window.libdecorFrame, window.globals.seat.proxy.raw, serial)
  else:
    window.xdgToplevel.move(window.globals.seat, serial)

proc toplevelResize(window: WindowWayland, serial: uint32, edge: `Xdg_toplevel/Resize_edge`) =
  if window.useLibdecor:
    libdecor_frame_resize(window.libdecorFrame, window.globals.seat.proxy.raw, serial, edge.uint32)
  else:
    window.xdgToplevel.resize(window.globals.seat, serial, edge)

proc toplevelShowWindowMenu(window: WindowWayland, serial: uint32, x, y: int32) =
  if window.useLibdecor:
    libdecor_frame_show_window_menu(window.libdecorFrame, window.globals.seat.proxy.raw, serial, x.cint, y.cint)
  else:
    window.xdgToplevel.show_window_menu(window.globals.seat, serial, x, y)

proc resize(window: WindowWayland, size: IVec2)

proc createLibdecorFrameIface(): LibdecorFrameInterface =
  LibdecorFrameInterface(
    configure: proc(frame: LibdecorFrame, cfg: LibdecorConfiguration, userData: pointer) {.cdecl.} =
      let win = cast[WindowWayland](userData)
      let wasConfiguring = win.configurePending
      win.configurePending = true
      defer:
        win.configurePending = wasConfiguring
      win.initialConfigureReceived = true
      var w, h: cint
      if libdecor_configuration_get_content_size(cfg, frame, w.addr, h.addr):
        if w > 0 and h > 0:
          win.resize(ivec2(w.int32, h.int32))
      else:
        w = win.m_size.x.cint
        h = win.m_size.y.cint

      var winState: uint32
      if libdecor_configuration_get_window_state(cfg, winState.addr):
        template handleState(k, flag, m: untyped) =
          let newVal = (winState and LibdecorWindowState.flag.uint32) != 0
          if win.m != newVal:
            win.m = newVal
            if win.opened: win.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
              window: win, kind: StateBoolChangedEventKind.k, value: win.m, isExternal: true
            )

        handleState maximized, maximized, m_maximized
        handleState fullscreen, fullscreen, m_fullscreen
        handleState focus, active, m_focused

      let state = libdecor_state_new(w, h)
      libdecor_frame_commit(frame, state, cfg)
      libdecor_state_free(state)
      redraw win
    ,
    close: proc(frame: LibdecorFrame, userData: pointer) {.cdecl.} =
      cast[WindowWayland](userData).closeRequested = true
    ,
    commit: proc(frame: LibdecorFrame, userData: pointer) {.cdecl.} =
      let win = cast[WindowWayland](userData)
      # A resize commits the synchronized decoration subsurfaces with the new buffer.
      if not win.resizeRenderPending:
        commit win.surface
    ,
    dismissPopup: nil)

proc setupOpaqueRegion(window: WindowWayland, size: IVec2, transparent: bool) =
  window.m_transparent = transparent
  if not transparent:
    let opaqueRegion = window.globals.compositor.create_region
    opaqueRegion.add(0, 0, size.x, size.y)
    window.surface.set_opaque_region(opaqueRegion)
    destroy opaqueRegion

proc toXdgPositionerAnchor(edge: Edge): `Xdg_positioner / Anchor` =
  case edge
  of Edge.topLeft: `Xdg_positioner / Anchor`.top_left
  of Edge.top: `Xdg_positioner / Anchor`.top
  of Edge.topRight: `Xdg_positioner / Anchor`.top_right
  of Edge.left: `Xdg_positioner / Anchor`.left
  of Edge.right: `Xdg_positioner / Anchor`.right
  of Edge.bottomLeft: `Xdg_positioner / Anchor`.bottom_left
  of Edge.bottom: `Xdg_positioner / Anchor`.bottom
  of Edge.bottomRight: `Xdg_positioner / Anchor`.bottom_right

proc toXdgPositionerGravity(edge: Edge): `Xdg_positioner / Gravity` =
  let xdgEdge = edge.flipPopupEdgeX().flipPopupEdgeY()
  case xdgEdge
  of Edge.topLeft: `Xdg_positioner / Gravity`.top_left
  of Edge.top: `Xdg_positioner / Gravity`.top
  of Edge.topRight: `Xdg_positioner / Gravity`.top_right
  of Edge.left: `Xdg_positioner / Gravity`.left
  of Edge.right: `Xdg_positioner / Gravity`.right
  of Edge.bottomLeft: `Xdg_positioner / Gravity`.bottom_left
  of Edge.bottom: `Xdg_positioner / Gravity`.bottom
  of Edge.bottomRight: `Xdg_positioner / Gravity`.bottom_right

proc toXdgConstraintAdjustment(
  adjustments: set[PopupConstraintAdjustment]
): uint32 =
  for adjustment in adjustments:
    result = result or (
      case adjustment
      of PopupConstraintAdjustment.pcaSlideX:
        `Xdg_positioner / Constraint_adjustment`.slide_x.uint32
      of PopupConstraintAdjustment.pcaSlideY:
        `Xdg_positioner / Constraint_adjustment`.slide_y.uint32
      of PopupConstraintAdjustment.pcaFlipX:
        `Xdg_positioner / Constraint_adjustment`.flip_x.uint32
      of PopupConstraintAdjustment.pcaFlipY:
        `Xdg_positioner / Constraint_adjustment`.flip_y.uint32
      of PopupConstraintAdjustment.pcaResizeX:
        `Xdg_positioner / Constraint_adjustment`.resize_x.uint32
      of PopupConstraintAdjustment.pcaResizeY:
        `Xdg_positioner / Constraint_adjustment`.resize_y.uint32
    )

proc popupParentXdgSurface(parent: WindowWayland): Xdg_surface =
  ## The xdg_surface that popups attach to. libdecor creates and owns it for
  ## windows with client-side decorations.
  if parent.xdgSurface != nil or not parent.useLibdecor or
      parent.libdecorFrame == nil or libdecor_frame_get_xdg_surface == nil:
    return parent.xdgSurface
  let rawSurface = libdecor_frame_get_xdg_surface(parent.libdecorFrame)
  if rawSurface != nil:
    # Borrowed from libdecor; siwin must not store or destroy it.
    result = Xdg_surface(proxy: Wl_proxy(raw: cast[ptr Wl_object](rawSurface)))

proc popupFrameOffset(parent: WindowWayland): IVec2 =
  ## Offset of the parent's content within its xdg window geometry, which
  ## includes libdecor's client-side decorations.
  if not parent.useLibdecor or parent.libdecorFrame == nil or
      libdecor_frame_translate_coordinate == nil:
    return
  var frameX, frameY: cint
  libdecor_frame_translate_coordinate(parent.libdecorFrame, 0, 0, frameX.addr, frameY.addr)
  ivec2(frameX.int32, frameY.int32)

proc createPopupPositioner(window: WindowWayland): Xdg_positioner =
  let placement = window.m_popupPlacement
  let parent = window.parentWindow().WindowWayland
  let popupSize = parent.toLogicalSize(placement.popupSize())
  let frameOffset = parent.popupFrameOffset()
  result = window.globals.xdgWmBase.create_positioner()
  result.set_size(popupSize.x, popupSize.y)
  result.set_anchor_rect(
    parent.toLogicalCoord(placement.anchorRectPos.x) + frameOffset.x,
    parent.toLogicalCoord(placement.anchorRectPos.y) + frameOffset.y,
    max(1'i32, parent.toLogicalSize(placement.anchorRectSize.x)),
    max(1'i32, parent.toLogicalSize(placement.anchorRectSize.y)),
  )
  result.set_anchor(placement.anchor.toXdgPositionerAnchor())
  result.set_gravity(placement.gravity.toXdgPositionerGravity())
  result.set_constraint_adjustment(placement.constraintAdjustment.toXdgConstraintAdjustment())
  result.set_offset(
    parent.toLogicalCoord(placement.offset.x),
    parent.toLogicalCoord(placement.offset.y),
  )
  if placement.reactive:
    result.set_reactive()
  if parent != nil:
    result.set_parent_size(parent.m_size.x, parent.m_size.y)


proc reportResize(window: WindowWayland) =
  if not window.initialResizeEventSent or not window.opened:
    return
  if window.m_rendersResizeSynchronously:
    window.resizeRenderPending = true
    window.redraw()
  window.eventsHandler.onResize.pushEvent ResizeEvent(window: window, size: window.size)

proc resize(window: WindowWayland, size: IVec2) =
  if window.releasing:
    return
  if size.x <= 0 or size.y <= 0:
    ## todo: means we should decide the size by ourselves
    return

  if window.m_size == size:
    return
    
  window.doResize size
  
  case window.kind
  of WindowWaylandKind.XdgSurface:
    if not window.m_resizable:
      window.toplevelSetMinSize(window.m_size.x, window.m_size.y)
      window.toplevelSetMaxSize(window.m_size.x, window.m_size.y)

  of WindowWaylandKind.PopupSurface:
    if window.xdgSurface != nil:
      window.xdgSurface.set_window_geometry(0, 0, window.m_size.x, window.m_size.y)
  of WindowWaylandKind.LayerSurface:
    window.layerShellSurface.set_size(window.m_size.x.uint32, window.m_size.y.uint32)

  window.reportResize()
  if window.kind == WindowWaylandKind.LayerSurface:
    window.redraw()


method `title=`*(window: WindowWayland, v: string) =
  case window.kind
  of WindowWaylandKind.XdgSurface:
    window.toplevelSetTitle(v)
  else: discard


proc setFrameless(window: WindowWayland, v: bool) =
  if window.useLibdecor:
    if window.libdecorFrame != nil: # prevent something crazy after realease
      libdecor_frame_set_visibility(window.libdecorFrame, not v)
    return

  if window.globals.serverDecorationManager != nil:
    if window.serverDecoration == nil:
      window.serverDecoration = window.globals.serverDecorationManager.get_toplevel_decoration(window.xdg_toplevel)
      
      window.serverDecoration.onConfigure:
        let newFrameless = case mode
        of client_side: true
        else: false
        if newFrameless == window.m_frameless: return
        
        window.m_frameless = newFrameless
        window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
          window: window, kind: StateBoolChangedEventKind.frameless, value: window.m_frameless, isExternal: true
        )

    window.serverDecoration.set_mode:
      if v: client_side
      else: server_side
    
    window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
      window: window, kind: StateBoolChangedEventKind.frameless, value: window.m_frameless, isExternal: false
    )


method `fullscreen=`*(window: WindowWayland, v: bool) =
  if window.kind != WindowWaylandKind.XdgSurface: return
  if window.m_fullscreen == v: return
  window.m_fullscreen = v
  window.toplevelSetFullscreen(v)


method `frameless=`*(window: WindowWayland, v: bool) =
  if window.m_frameless == v: return
  window.m_frameless = v
  if window.kind != WindowWaylandKind.XdgSurface: return
  if window.m_fullscreen: return  # no system decorations needed for fullscreen windows
  window.setFrameless(v)


method `rendersResizeSynchronously=`*(window: WindowWayland, v: bool) =
  window.m_rendersResizeSynchronously = v
  if not v:
    window.resizeRenderPending = false

method `size=`*(window: WindowWayland, v: IVec2) =
  if window.fullscreen:
    window.fullscreen = false

  if v.x <= 0 or v.y <= 0:
    raise RangeDefect.newException("size must be > 0")

  window.resize(v)
  redraw window


method `pos=`*(window: WindowWayland, v: IVec2) =
  if window.m_pos == v: return
  window.m_pos = v

  if window.fullscreen:
    window.fullscreen = false
  
  if window.plasmaSurface != nil:
    window.plasmaSurface.set_position(v.x, v.y)
  
  else:
    # there are no protocol to force move window for Mutter (Gnome) and Weston compositors.
    # there are zwlr_layer_shell_v1 for wlroots-based (and kde) compositors,
    # but it doesnt seem to be the right protocol to use to move window
    discard
  
  # since no compositor notifies us about window movement, let's emulate such event
  if window.opened: window.eventsHandler.onWindowMove.pushEvent WindowMoveEvent(window: window, pos: v)


proc cursorShape(kind: BuiltinCursor): `Wp_cursor_shape_device_v1 / Shape` =
  ## maps builtin cursor to wp_cursor_shape_device_v1 shape
  case kind
  of BuiltinCursor.wait:            `Wp_cursor_shape_device_v1 / Shape`.wait
  of BuiltinCursor.arrowWait:       `Wp_cursor_shape_device_v1 / Shape`.progress
  of BuiltinCursor.pointingHand:    `Wp_cursor_shape_device_v1 / Shape`.pointer
  of BuiltinCursor.grab:            `Wp_cursor_shape_device_v1 / Shape`.grab
  of BuiltinCursor.text:            `Wp_cursor_shape_device_v1 / Shape`.text
  of BuiltinCursor.cross:           `Wp_cursor_shape_device_v1 / Shape`.crosshair
  of BuiltinCursor.sizeAll:         `Wp_cursor_shape_device_v1 / Shape`.move
  of BuiltinCursor.sizeHorizontal:  `Wp_cursor_shape_device_v1 / Shape`.ew_resize
  of BuiltinCursor.sizeVertical:    `Wp_cursor_shape_device_v1 / Shape`.ns_resize
  of BuiltinCursor.sizeTopLeft:     `Wp_cursor_shape_device_v1 / Shape`.nw_resize
  of BuiltinCursor.sizeTopRight:    `Wp_cursor_shape_device_v1 / Shape`.ne_resize
  of BuiltinCursor.sizeBottomLeft:  `Wp_cursor_shape_device_v1 / Shape`.sw_resize
  of BuiltinCursor.sizeBottomRight: `Wp_cursor_shape_device_v1 / Shape`.se_resize
  else: `Wp_cursor_shape_device_v1 / Shape`.default  # arrow, arrowUp, arrowRight and hided have no corresponding shapes


proc hidePointerCursor(globals: SiwinGlobalsWayland) =
  # setting a nil surface as pointer cursor hides the pointer image
  var hiddenSurface: Wl_surface
  globals.seat_pointer.set_cursor(globals.pointerEnterSerial, hiddenSurface, 0, 0)


proc applyImageCursor(window: WindowWayland, image: ImageCursor) =
  let globals = window.globals
  if globals.shm == nil: return

  if image.pixels.size.x * image.pixels.size.y == 0:
    hidePointerCursor(globals)
    return

  # shared memory requires premultiplied pixels in argb8888 (bgra_32bit byte order)
  let sourceFormat = image.pixels.format
  var pixels = image.pixels

  if window.imageCursorBuffer == nil or window.imageCursorBufferSize != pixels.size:
    window.imageCursorBuffer = globals.create(globals.shm, pixels.size, `WlShm / Format`.argb8888, bufferCount = 1)
    window.imageCursorBufferSize = pixels.size
  copyMem(window.imageCursorBuffer.dataAddr, pixels.data, pixels.size.x * pixels.size.y * 4)
  convertPixelsInplace(window.imageCursorBuffer.dataAddr, pixels.size, sourceFormat, PixelBufferFormat.bgra_32bit)

  if window.imageCursorSurface == nil:
    window.imageCursorSurface = globals.compositor.create_surface()
  window.imageCursorSurface.attach(window.imageCursorBuffer.buffer, 0, 0)
  commit window.imageCursorSurface

  globals.seat_pointer.set_cursor(globals.pointerEnterSerial, window.imageCursorSurface, image.origin.x.int32, image.origin.y.int32)


proc applyCursor(window: WindowWayland) =
  ## shows window.m_cursor as the pointer cursor,
  ## called on pointer enter and from `cursor=` while pointer is over the window
  let globals = window.globals
  if window.m_cursor.kind == builtin:
    if window.m_cursor.builtin == BuiltinCursor.hided:
      hidePointerCursor(globals)

    elif globals.cursorShapeManager != nil:
      # load all cursors from wp_cursor_shape_device_v1
      if globals.cursorShapeDevice == nil:
        globals.cursorShapeDevice = globals.cursorShapeManager.get_pointer(globals.seat_pointer)
      globals.cursorShapeDevice.set_shape(globals.pointerEnterSerial, cursorShape(window.m_cursor.builtin))

    else:
      # compositor doesn't support cursor-shape-v1:
      # show the default cursor loaded from the system XCursor theme
      if window.themeCursor == nil:
        window.themeCursor = globals.loadBuiltinCursor(BuiltinCursor.arrow)
      globals.seat_pointer.set_cursor(globals.pointerEnterSerial, window.themeCursor.surface, window.themeCursor.hotspot.x, window.themeCursor.hotspot.y)

  else:
    applyImageCursor(window, window.m_cursor.image)


method `cursor=`*(window: WindowWayland, v: Cursor) =
  if v.kind == builtin and window.m_cursor.kind == builtin and v.builtin == window.m_cursor.builtin: return
  window.m_cursor = v

  # cursor can be applied only when pointer is over this window,
  # otherwise it will be applied on next pointer enter event
  if window.globals.seat_pointer == nil or window != window.globals.seat_pointer_currentWindow.WindowWayland: return
  applyCursor(window)

method reposition*(window: WindowWayland, v: PopupPlacement) =
  procCall window.Window.reposition(v)
  if window.kind != WindowWaylandKind.PopupSurface or window.xdgPopup == nil:
    return

  let positioner = window.createPopupPositioner()
  defer: destroy positioner

  inc window.popupRepositionToken
  window.xdgPopup.reposition(positioner, window.popupRepositionToken)
  redraw window

proc applyToplevelIcon(window: WindowWayland, icon: Xdg_toplevel_icon_v1) =
  let manager = window.globals.xdgToplevelIconManager
  if manager == nil or window.surface == nil:
    return

  let toplevel = window.toplevelForIcon()
  if toplevel == nil:
    return

  manager.set_icon(toplevel, icon)
  commit window.surface


method `icon=`*(window: WindowWayland, v: nil.typeof) =
  clearToplevelIconResources(window)
  window.applyToplevelIcon(typeof(window.toplevelIcon).default)

method `icon=`*(window: WindowWayland, v: PixelBuffer) =
  if v.size.x * v.size.y == 0 or v.data == nil:
    window.icon = nil
    return

  if window.globals.xdgToplevelIconManager == nil or window.globals.shm == nil:
    return

  let toplevel = window.toplevelForIcon()
  if toplevel == nil:
    return

  clearToplevelIconResources(window)

  let iconSize = max(v.size.x, v.size.y)
  if iconSize <= 0:
    window.icon = nil
    return

  let sourcePixelCount = (v.size.x * v.size.y).int
  var sourcePixels = newSeq[Color32bit](sourcePixelCount)
  copyMem(sourcePixels[0].addr, v.data, sourcePixelCount * sizeof(Color32bit))

  var converted = PixelBuffer(data: sourcePixels[0].addr, size: v.size, format: v.format)
  convertPixelsInplace(converted.data, converted.size, v.format, PixelBufferFormat.bgra_32bit)

  var squarePixels = newSeq[Color32bit](iconSize.int * iconSize.int)
  let rowBytes = v.size.x.int * sizeof(Color32bit)
  let offsetX = ((iconSize - v.size.x) div 2).int
  let offsetY = ((iconSize - v.size.y) div 2).int
  for y in 0..<v.size.y.int:
    let srcOffset = y * v.size.x.int
    let dstOffset = (y + offsetY) * iconSize.int + offsetX
    copyMem(squarePixels[dstOffset].addr, sourcePixels[srcOffset].addr, rowBytes)

  let iconBuffer = window.globals.create(
    window.globals.shm,
    ivec2(iconSize, iconSize),
    `WlShm / Format`.argb8888,
    bufferCount = 1,
  )
  copyMem(iconBuffer.dataAddr, squarePixels[0].addr, squarePixels.len * sizeof(Color32bit))

  let icon = window.globals.xdgToplevelIconManager.create_icon()
  icon.add_buffer(iconBuffer.buffer, 1)
  window.globals.xdgToplevelIconManager.set_icon(toplevel, icon)
  commit window.surface

  window.toplevelIcon = icon
  window.toplevelIconBuffers = @[iconBuffer]


method pixelBuffer*(window: WindowWaylandSoftwareRendering): PixelBuffer =
  if window.buffer == nil:
    window.doResize(window.m_size)

  PixelBuffer(
    data: (if window.buffer == nil: nil else: window.buffer.dataAddr),
    size: window.bufferSize(window.m_size),
    format: (if window.transparent: PixelBufferFormat.bgrx_32bit else: PixelBufferFormat.bgru_32bit)
  )


method swapBuffers(window: WindowWaylandSoftwareRendering) =
  if window.m_closed:
    return
  if not window.softwarePresentEnabled:
    return

  if window.buffer == nil:
    if window.m_size.x <= 0 or window.m_size.y <= 0:
      return
    window.doResize(window.m_size)
  if window.buffer == nil:
    return

  let scaledSize = window.bufferSize(window.m_size)
  window.surface.attach(window.buffer.buffer, 0, 0)
  window.surface.damage_buffer(0, 0, scaledSize.x, scaledSize.y)
  commit window.surface
  window.buffer.swapBuffers()


method `maximized=`*(window: WindowWayland, v: bool) =
  if window.kind != WindowWaylandKind.XdgSurface: return
  if window.m_maximized == v: return
  if window.fullscreen:
    window.fullscreen = false
  window.m_maximized = v

  window.toplevelSetMaximized(v)

  if window.opened: window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
    window: window, kind: StateBoolChangedEventKind.maximized, value: window.m_maximized
  )


proc setLayer*(window: WindowWayland, layer: Layer) =
  let converted = `Zwlr_layer_shell_v1/Layer`(layer.int)

  if window.layerShellSurface == nil:
    raise newException(
      ValueError,
      "Attempt to set surface layer when layer shell surface hasn't been initialized." &
      "\nHint: Pass `kind` as `WindowWaylandKind.LayerSurface` when constructing this window."
    )

  window.layerShellSurface.set_layer(converted)


proc releaseAllKeys(window: WindowWayland) =
  ## release all pressed keys
  ## needed when window loses focus
  for k in window.keyboard.pressed.items.toSeq:
    window.keyboard.pressed.excl k
    window.refreshKeyboardModifiers()
    if window.opened: window.eventsHandler.onKey.pushEvent KeyEvent(
      window: window, key: k, pressed: false, repeated: false, generated: true, modifiers: window.keyboard.modifiers
    )
  window.lastPressedKey = Key.unknown
  window.lastPressedRawKeyDown = false
  window.lastTextEntered = ""


method `minimized=`*(window: WindowWayland, v: bool) =
  window.m_minimized = v
  if not v:
    ## todo
  else:
    if window.kind == WindowWaylandKind.XdgSurface:
      window.toplevelSetMinimized()


method `resizable=`*(window: WindowWayland, v: bool) =
  if window.kind != WindowWaylandKind.XdgSurface: return
  window.m_resizable = v
  let size = window.m_size

  if v:
    window.toplevelSetMinSize(window.m_minSize.x, window.m_minSize.y)
    window.toplevelSetMaxSize(window.m_maxSize.x, window.m_maxSize.y)
  else:
    window.toplevelSetMinSize(size.x, size.y)
    window.toplevelSetMaxSize(size.x, size.y)


method `minSize=`*(window: WindowWayland, v: IVec2) =
  window.m_minSize = v
  if not window.m_resizable: return
  if window.kind == WindowWaylandKind.XdgSurface:
    window.toplevelSetMinSize(v.x, v.y)


method `maxSize=`*(window: WindowWayland, v: IVec2) =
  window.m_maxSize = v
  if not window.m_resizable: return
  if window.kind == WindowWaylandKind.XdgSurface:
    window.toplevelSetMaxSize(v.x, v.y)

method startInteractiveMove*(window: WindowWayland, pos: Option[Vec2]) =
  expectExtension window.globals.seat
  if window.kind == WindowWaylandKind.XdgSurface:
    window.toplevelMove(window.lastMouseButtonEventSerial)

method startInteractiveResize*(window: WindowWayland, edge: Edge, pos: Option[Vec2]) =
  expectExtension window.globals.seat

  if window.kind == WindowWaylandKind.XdgSurface:
    let edgeVal = case edge
      of Edge.topLeft:     `Xdg_toplevel/Resize_edge`.top_left
      of Edge.top:         `Xdg_toplevel/Resize_edge`.top
      of Edge.topRight:    `Xdg_toplevel/Resize_edge`.top_right
      of Edge.right:       `Xdg_toplevel/Resize_edge`.right
      of Edge.bottomRight: `Xdg_toplevel/Resize_edge`.bottom_right
      of Edge.bottom:      `Xdg_toplevel/Resize_edge`.bottom
      of Edge.bottomLeft:  `Xdg_toplevel/Resize_edge`.bottom_left
      of Edge.left:        `Xdg_toplevel/Resize_edge`.left

    window.toplevelResize(window.lastMouseButtonEventSerial, edgeVal)

method showWindowMenu*(window: WindowWayland, pos: Option[Vec2]) =
  let pos = pos.get(window.mouse.pos).ivec2
  let logicalPos = ivec2(window.toLogicalLength(pos.x), window.toLogicalLength(pos.y))
  window.toplevelShowWindowMenu(window.lastMouseButtonEventSerial, logicalPos.x, logicalPos.y)


method setInputRegion*(window: WindowWayland, pos, size: Vec2) =
  procCall window.Window.setInputRegion(pos, size)
  
  let logicalPos = vec2(window.toLogicalLength(pos.x), window.toLogicalLength(pos.y))
  let logicalSize = vec2(
    max(1'f32, window.toLogicalLength(size.x)),
    max(1'f32, window.toLogicalLength(size.y)),
  )

  let region = window.globals.compositor.create_region
  region.add(
    logicalPos.x.int32,
    logicalPos.y.int32,
    logicalSize.x.int32,
    logicalSize.y.int32,
  )
  
  window.surface.set_input_region(region)
  # window.xdgSurface.set_window_geometry(pos.x.int32, pos.y.int32, size.x.int32, size.y.int32)
  
  destroy region


proc replicateWindowTitleAndBorderBehaviour(window: WindowWayland, prevMousePos: Vec2) =
  if window.mouse.pressed != {MouseButton.left} or window.clicking != {MouseButton.left}: return
  
  case window.windowPartAt(prevMousePos)
  of WindowPart.title:                window.startInteractiveMove(some prevMousePos)
  of WindowPart.border_top_left:      window.startInteractiveResize(Edge.topLeft, some prevMousePos)
  of WindowPart.border_top_right:     window.startInteractiveResize(Edge.topRight, some prevMousePos)
  of WindowPart.border_bottom_left:   window.startInteractiveResize(Edge.bottomLeft, some prevMousePos)
  of WindowPart.border_bottom_right:  window.startInteractiveResize(Edge.bottomRight, some prevMousePos)
  of WindowPart.border_top:           window.startInteractiveResize(Edge.top, some prevMousePos)
  of WindowPart.border_bottom:        window.startInteractiveResize(Edge.bottom, some prevMousePos)
  of WindowPart.border_left:          window.startInteractiveResize(Edge.left, some prevMousePos)
  of WindowPart.border_right:         window.startInteractiveResize(Edge.right, some prevMousePos)
  else: discard


proc configureSurface*(window: WindowWayland)

method `visible=`*(window: WindowWayland, v: bool) =
  if v == window.m_visible: return
  window.m_visible = v
  if v and window.resizeRenderPending:
    window.redraw()
  # Wayland has no hide request: a surface is unmapped by committing a null
  # buffer, and is mapped again by starting over -- an initial commit
  # without a buffer, then the configure acknowledged before the next
  # buffer is attached (xdg-shell). Only the plain xdg_toplevel path does
  # this; libdecor frames and popups keep the previous behaviour.
  if window.surface.proxy.raw == nil or window.libdecorFrame != nil or
      window.xdgToplevel.proxy.raw == nil:
    return
  if not v:
    window.surface.attach(Wl_buffer(), 0, 0)
    window.surface.commit()
    window.initialConfigureReceived = false
    discard wl_display_flush(window.globals.display.raw)
  elif not window.initialConfigureReceived:
    window.configureSurface()
    window.redrawRequested = true

proc initSeatEvents*(globals: SiwinGlobalsWayland) =
  if not globals.seatEventsInitialized:
    globals.seatEventsInitialized = true
    globals.seatCapabilitiesChanged = proc(updatedGlobals: SiwinGlobalsWayland) =
      updatedGlobals.initSeatEvents()

  if globals.seat == nil: return

  if `WlSeat / Capability`.`pointer` in globals.seatCapabilities and
      globals.seat_pointer == nil:
    globals.seat_pointer = globals.seat.get_pointer

    globals.seat_pointer.onEnter:
      if surface == nil: return
      let window = globals.associatedWindows.getOrDefault(surface.proxy.raw.id, nil).WindowWayland
      if window == nil: return
      globals.seat_pointer_currentWindow = window

      window.clicking = {}
      window.enterSerial = serial
      globals.pointerEnterSerial = serial
      globals.lastSeatEventSerial = serial
      window.mouse.pos = window.reportedPointerPos(surface_x, surface_y)

      applyCursor(window)

      replicateWindowTitleAndBorderBehaviour(window, window.mouse.pos)

      if window.opened: window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.enter)
    

    globals.seat_pointer.onLeave:
      globals.seat_pointer_currentWindow = nil
      if surface == nil: return
      let window = globals.associatedWindows.getOrDefault(surface.proxy.raw.id, nil).WindowWayland
      if window == nil: return

      replicateWindowTitleAndBorderBehaviour(window, window.mouse.pos)
      
      window.clicking = {}
      if window.opened: window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.leave)
      
      # we don't unpress buttons on leave, because we "capture" mouse
    

    globals.seat_pointer.onMotion:
      globals.associatedWindows_queueRemove_insteadOf_removingInstantly = true
      defer:
        globals.associatedWindows_queueRemove_insteadOf_removingInstantly = false
        globals.removeQueuedAssociatedWindows()

      for window in globals.associatedWindows.values.toSeq():
        let window = window.WindowWayland
        if (
          (window.mouse.pressed.len == 0) and
          window != globals.seat_pointer_currentWindow.WindowWayland
        ): continue

        replicateWindowTitleAndBorderBehaviour(window, window.mouse.pos)

        window.clicking = {}
        window.mouse.pos = window.reportedPointerPos(surface_x, surface_y)
        if window.opened: window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.move)
    

    globals.seat_pointer.onButton:
      let button = case button
      of 0x110: MouseButton.left
      of 0x111: MouseButton.right
      of 0x112: MouseButton.middle
      of 0x115: MouseButton.forward
      of 0x116: MouseButton.backward
      else: return  # todo?

      let nows = initDuration(milliseconds = time.int64)

      # iterate over all windows, in case there are some which currently "holding" pressed mouse
      globals.associatedWindows_queueRemove_insteadOf_removingInstantly = true
      defer:
        globals.associatedWindows_queueRemove_insteadOf_removingInstantly = false
        globals.removeQueuedAssociatedWindows()
      
      for window in globals.associatedWindows.values.toSeq():
        let window = window.WindowWayland
        if (
          (state != `WlPointer / Button_state`.released or button notin window.mouse.pressed) and
          window != globals.seat_pointer_currentWindow.WindowWayland
        ): continue

        window.lastMouseButtonEventSerial = serial
        globals.lastSeatEventSerial = serial
        if state == `WlPointer / Button_state`.pressed:
          window.mouse.pressed.incl button
          window.clicking.incl button

          if (nows - window.lastClickTime).inMilliseconds < 200:
            if window.opened: window.eventsHandler.onClick.pushEvent ClickEvent(
              window: window, button: button, pos: window.mouse.pos, double: true
            )
            window.doubleClickHandled = true
          else:
            window.doubleClickHandled = false
        else:
          window.mouse.pressed.excl button
          if button in window.clicking:
            if not window.doubleClickHandled:
              if window.opened: window.eventsHandler.onClick.pushEvent ClickEvent(
                window: window, button: button, pos: window.mouse.pos, double: false
              )
              window.lastClickTime = nows
            window.clicking.excl button

        if window.opened: window.eventsHandler.onMouseButton.pushEvent MouseButtonEvent(window: window, button: button, pressed: state == `WlPointer / Button_state`.pressed, generated: false)


    globals.seat_pointer.onAxis_source:
      globals.seat_pointer_lastAxisSource = axis_source

    globals.seat_pointer.onAxis:
      if globals.seat_pointer_currentWindow == nil: return
      let window = globals.seat_pointer_currentWindow.WindowWayland

      const kde_default_mousewheel_scroll_length = 15

      let device =
        case globals.seat_pointer_lastAxisSource
        of `Wl_pointer / Axis_source`.wheel, `Wl_pointer / Axis_source`.wheel_tilt:
          ScrollDeviceKind.discrete
        of `Wl_pointer / Axis_source`.finger, `Wl_pointer / Axis_source`.continuous:
          ScrollDeviceKind.continuous

      if axis == `WlPointer / Axis`.vertical_scroll:
        if window.opened: window.eventsHandler.onScroll.pushEvent ScrollEvent(
          window: window, delta: value / kde_default_mousewheel_scroll_length, deltaX: 0, device: device
        )
      elif axis == `WlPointer / Axis`.horizontal_scroll:
        if window.opened: window.eventsHandler.onScroll.pushEvent ScrollEvent(
          window: window, delta: 0, deltaX: value / kde_default_mousewheel_scroll_length, device: device
        )
      else:
        return


  if `WlSeat / Capability`.keyboard in globals.seatCapabilities and
      globals.seat_keyboard == nil:
    globals.seat_keyboard = globals.seat.get_keyboard
    # Default repeat values; compositor-provided repeat_info overrides these.
    globals.seat_keyboard_repeatSettings = (rate: 25, delay: 600)

    globals.seat_keyboard.onKeymap:
      updateKeymap(fd, size)


    globals.seat_keyboard.onEnter:
      if surface == nil or surface.proxy.raw.id notin globals.associatedWindows: return
      let window = globals.associatedWindows[surface.proxy.raw.id].WindowWayland
      globals.seat_keyboard_currentWindow = window
      globals.lastSeatEventSerial = serial
      
      for key in keys.toSeq(uint32):
        if global_xkb_state != nil:
          discard global_xkb_state.xkb_state_update_key(key + 8, XKB_KEY_DIRECTION_DOWN)

        let siwinKey = waylandKeyToKey(key)
        if siwinKey == Key.unknown: continue

        window.keyboard.pressed.incl siwinKey
        window.refreshKeyboardModifiers()
        if window.opened: window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: siwinKey, pressed: true, generated: true, modifiers: window.keyboard.modifiers
        )
        window.lastPressedKey = siwinKey
        window.lastTextEntered = ""
        window.lastPressedKeyTime = getMonoTime()


    globals.seat_keyboard.onLeave:
      globals.seat_keyboard_currentWindow = nil
      if surface == nil or surface.proxy.raw.id notin globals.associatedWindows: return
      let window = globals.associatedWindows[surface.proxy.raw.id].WindowWayland
      globals.lastSeatEventSerial = serial

      window.releaseAllKeys()
    

    globals.seat_keyboard.onKey:
      if globals.seat_keyboard_currentWindow == nil: return
      let window = globals.seat_keyboard_currentWindow.WindowWayland

      let pressed = state != `WlKeyboard / Key_state`.released

      if pressed:
        window.lastPressedRawKeycode = key
        window.lastPressedRawKeyDown = true
        window.lastPressedKeyTime = getMonoTime()
        window.lastTextEntered = ""
      elif key == window.lastPressedRawKeycode:
        window.lastPressedRawKeyDown = false
      globals.lastSeatEventSerial = serial

      if global_xkb_state != nil:
        discard global_xkb_state.xkb_state_update_key(
          key + 8, (if pressed: XKB_KEY_DIRECTION_DOWN else: XKB_KEY_DIRECTION_UP)
        )
      
      let siwinKey = waylandKeyToKey(key)

      if siwinKey != Key.unknown:
        if pressed:
          window.keyboard.pressed.incl siwinKey
        else:
          window.keyboard.pressed.excl siwinKey

        if pressed:
          if siwinKey notin Key.lcontrol..Key.rsystem:
            window.lastPressedKey = siwinKey
          else:
            window.lastPressedKey = Key.unknown
      else:
        window.lastPressedKey = Key.unknown
      
      window.refreshKeyboardModifiers()
      if siwinKey != Key.unknown and window.opened:
        window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: siwinKey, pressed: pressed, modifiers: window.keyboard.modifiers
        )

      var text = waylandKeyToString(key)
      if ModifierKey.control in window.keyboard.modifiers: text = ""
      if text.len == 1 and (text[0] < 32.char or text[0] == 127.char): text = ""

      if pressed and text != "":
        if window.opened: window.eventsHandler.onTextInput.pushEvent TextInputEvent(
          window: window, text: text
        )

        window.lastTextEntered = text

    
    globals.seat_keyboard.onModifiers:
      globals.lastSeatEventSerial = serial
      discard global_xkb_state.xkb_state_update_mask(mods_depressed, mods_latched, mods_locked, 0, 0, group)
      if globals.seat_keyboard_currentWindow != nil:
        globals.seat_keyboard_currentWindow.WindowWayland.refreshKeyboardModifiers()
    

    globals.seat_keyboard.onRepeat_info:
      if rate > 0 and delay >= 0:
        globals.seat_keyboard_repeatSettings = (rate: rate, delay: delay)
  

  if globals.tabletManager != nil and globals.seat_tablet == nil:
    globals.seat_tablet = globals.tabletManager.get_tablet_seat(globals.seat)
    
    globals.seat_tablet.onTool_added:
      # note: here nim closures ability to capture variables inside function scope is used
      # todo: change wayland callbacks to {.nimcall.} instead of {.closure.} and explicitly handle captures
      inc globals.lastTouchId
      let touchId = globals.lastTouchId
      let tool = construct(
        id.proxy.raw, globals.interfaces.addr,
        Zwp_tablet_tool_v2, `Zwp_tablet_tool_v2 / dispatch`, `Zwp_tablet_tool_v2 / Callbacks`
      )
      var currentWindow: WindowWayland = nil
      var touch = Touch(id: touchId, device: TouchDeviceKind.graphicsTablet)

      tool.onRemoved:
        destroy tool

      tool.onProximity_in:
        if surface == nil: return
        let window = globals.associatedWindows.getOrDefault(surface.proxy.raw.id, nil).WindowWayland
        if window == nil: return
        currentWindow = window
        
        window.touchScreen.touches[touchId] = touch
        window.enterSerial = serial
        globals.lastSeatEventSerial = serial

        replicateWindowTitleAndBorderBehaviour(window, window.mouse.pos)

        if window.opened: window.eventsHandler.onTouchMove.pushEvent TouchMoveEvent(
          window: window, touch: touch, pos: touch.pos, kind: MouseMoveKind.enter
        )
      
      tool.onProximity_out:
        if currentWindow != nil:
          if currentWindow.opened: currentWindow.eventsHandler.onTouchMove.pushEvent TouchMoveEvent(
            window: currentWindow, touch: touch, pos: touch.pos, kind: MouseMoveKind.leave
          )
        currentWindow = nil
      
      tool.onMotion:
        touch.pos = vec2(x, y)

        if currentWindow != nil:
          if currentWindow.opened: currentWindow.eventsHandler.onTouchMove.pushEvent TouchMoveEvent(
            window: currentWindow, touch: touch, pos: touch.pos, kind: MouseMoveKind.move
          )
      
      tool.onDown:
        touch.pressed = true
        globals.lastSeatEventSerial = serial

        if currentWindow != nil:
          if currentWindow.opened: currentWindow.eventsHandler.onTouch.pushEvent TouchEvent(
            window: currentWindow, touch: touch, pressed: touch.pressed
          )
      
      tool.onUp:
        touch.pressed = false

        if currentWindow != nil:
          if currentWindow.opened: currentWindow.eventsHandler.onTouch.pushEvent TouchEvent(
            window: currentWindow, touch: touch, pressed: touch.pressed
          )
      
      tool.onPressure:
        touch.pressure = pressure.int / 65535

        if currentWindow != nil:
          if currentWindow.opened: currentWindow.eventsHandler.onTouchPressureChanged.pushEvent TouchPressureChangedEvent(
            window: currentWindow, touch: touch, pressure: touch.pressure
          )




proc setIdleInhibit*(window: WindowWayland, state: bool) =
  #? should the proc be named `idleInhibit=`?
  if window.globals.idleInhibitManager == nil:
    return

  if state:
    if window.idleInhibitor != nil:
      #? should we return without an error here instead?
      raise newException(ValueError, "`setIdleInhibit(true)` was called even though this window already has an active inhibitor")

    window.idleInhibitor = window.globals.idleInhibitManager.create_inhibitor(window.surface)
  else:
    if window.idleInhibitor == nil:
      #? should we return without an error here instead?
      raise newException(ValueError, "`setIdleInhibit(false)` was called even though the window has no active inhibitor")
    
    window.idleInhibitor.destroy()
    window.idleInhibitor.proxy.raw = nil


proc initDataDeviceManagerEvents*(globals: SiwinGlobalsWayland) =
  if globals.dataDeviceManagerEventsInitialized: return
  globals.dataDeviceManagerEventsInitialized = true

  if globals.dataDeviceManager == nil: return
  if globals.seat == nil: return

  globals.data_device = globals.dataDeviceManager.get_data_device(globals.seat)

  globals.data_device.onDataOffer:
    if globals.unindentified_data_offer != nil:
      destroy globals.unindentified_data_offer
      globals.unindentified_data_offer_mimeTypes = @[]

    globals.unindentified_data_offer = id.proxy.raw.construct(
      globals.interfaces.`iface Wl_data_offer`.addr, Wl_data_offer, `Wl_data_offer/dispatch`, `Wl_data_offer/Callbacks`
    )

    globals.unindentified_data_offer.onOffer:
      globals.unindentified_data_offer_mimeTypes.add $mime_type

  globals.data_device.onSelection:
    if globals.current_selection_data_offer != nil:
      destroy globals.current_selection_data_offer
    
    globals.current_selection_data_offer = globals.unindentified_data_offer
    var offered_mime_types = globals.unindentified_data_offer_mimeTypes
    
    if globals.unindentified_data_offer != nil:
      globals.unindentified_data_offer.proxy.raw = nil
    globals.unindentified_data_offer_mimeTypes = @[]
  
    globals.initClipboardsIfNeeded()
  
    globals.primaryClipboard.availableKinds = {}
    globals.primaryClipboard.availableMimeTypes = @[]

    if globals.current_selection_data_offer == nil:
      return

    globals.current_selection_data_offer.onOffer:
      offered_mime_types.add $mime_type
    
    discard wl_display_roundtrip globals.display.raw  # get all the mime types
    
    for mime_type in offered_mime_types:
      if mime_type in ["UTF8_STRING", "STRING", "TEXT", "text/plain", "text/plain;charset=utf-8"]:
        globals.primaryClipboard.availableKinds.incl ClipboardContentKind.text

      if mime_type in ["text/uri-list"]:
        globals.primaryClipboard.availableKinds.incl ClipboardContentKind.files

      if mime_type notin globals.primaryClipboard.availableMimeTypes:
        globals.primaryClipboard.availableMimeTypes.add mime_type

    globals.primaryClipboard.onContentChanged.pushEvent ClipboardContentChangedEvent(
      clipboard: globals.primaryClipboard,
      availableKinds: globals.primaryClipboard.availableKinds,
      availableMimeTypes: globals.primaryClipboard.availableMimeTypes,
    )

  globals.data_device.onEnter:
    if globals.current_dnd_data_offer != nil:
      destroy globals.current_dnd_data_offer

    globals.current_dnd_data_offer = globals.unindentified_data_offer
    globals.current_dnd_data_offer_mimeTypes = globals.unindentified_data_offer_mimeTypes

    if globals.unindentified_data_offer != nil:
      globals.unindentified_data_offer.proxy.raw = nil
    globals.unindentified_data_offer_mimeTypes = @[]

    globals.current_dnd_surface_id = surface.proxy.raw.id

    globals.initClipboardsIfNeeded()
    globals.dragndropClipboard.availableKinds = {}
    globals.dragndropClipboard.availableMimeTypes = @[]

    for mimeType in globals.current_dnd_data_offer_mimeTypes:
      if mimeType in ["text/plain", "text/plain;charset=utf-8", "UTF8_STRING", "STRING", "TEXT"]:
        globals.dragndropClipboard.availableKinds.incl ClipboardContentKind.text
      if mimeType in ["text/uri-list"]:
        globals.dragndropClipboard.availableKinds.incl ClipboardContentKind.files
      if mimeType notin globals.dragndropClipboard.availableMimeTypes:
        globals.dragndropClipboard.availableMimeTypes.add mimeType

    if globals.current_dnd_data_offer != nil:
      let preferredMime =
        if "text/plain;charset=utf-8" in globals.current_dnd_data_offer_mimeTypes: "text/plain;charset=utf-8"
        elif "text/uri-list" in globals.current_dnd_data_offer_mimeTypes: "text/uri-list"
        elif globals.current_dnd_data_offer_mimeTypes.len > 0: globals.current_dnd_data_offer_mimeTypes[0]
        else: ""
      if preferredMime != "":
        globals.current_dnd_data_offer.accept(serial, preferredMime.cstring)
      globals.current_dnd_data_offer.set_actions(
        `Wl_data_device_manager / Dnd_action`.copy,
        `Wl_data_device_manager / Dnd_action`.copy
      )

  globals.data_device.onLeave:
    if globals.current_dnd_data_offer != nil:
      destroy globals.current_dnd_data_offer
      globals.current_dnd_data_offer.proxy.raw = nil
    globals.current_dnd_data_offer_mimeTypes = @[]
    globals.current_dnd_surface_id = 0

  globals.data_device.onMotion:
    if globals.current_dnd_data_offer != nil and globals.current_dnd_data_offer_mimeTypes.len > 0:
      let preferredMime =
        if "text/plain;charset=utf-8" in globals.current_dnd_data_offer_mimeTypes: "text/plain;charset=utf-8"
        elif "text/uri-list" in globals.current_dnd_data_offer_mimeTypes: "text/uri-list"
        else: globals.current_dnd_data_offer_mimeTypes[0]
      globals.current_dnd_data_offer.accept(0, preferredMime.cstring)

  globals.data_device.onDrop:
    let targetWindow = globals.associatedWindows.getOrDefault(globals.current_dnd_surface_id)
    if targetWindow != nil and targetWindow.opened:
      targetWindow.eventsHandler.onDrop.pushEvent DropEvent(window: targetWindow)

    if globals.current_dnd_data_offer != nil:
      globals.current_dnd_data_offer.finish()
      destroy globals.current_dnd_data_offer
      globals.current_dnd_data_offer.proxy.raw = nil
    globals.current_dnd_data_offer_mimeTypes = @[]
    globals.current_dnd_surface_id = 0

  discard wl_display_roundtrip globals.display.raw


proc setupWindow*(window: WindowWayland, fullscreen, frameless, transparent: bool, size: IVec2, class: string) =
  const FractionalScaleDenominator = 120'f32

  proc applySurfaceScale(window: WindowWayland) =
    if window.surface == nil:
      return
    window.surface.set_buffer_scale(window.bufferScale())
    if window.m_size.x > 0 and window.m_size.y > 0:
      window.doResize(window.m_size)
      window.reportResize()
      window.redraw()

  expectExtension window.globals.compositor
  expectExtension window.globals.xdgWmBase
  
  window.globals.initSeatEvents()
  
  window.surface = window.globals.compositor.create_surface
  window.globals.associatedWindows[window.surface.proxy.raw.id] = window
  if window.globals.viewporter.proxy != nil:
    window.viewport = window.globals.viewporter.get_viewport(window.surface)
    window.viewport.set_destination(size.x, size.y)
  if window.globals.fractionalScaleManager.proxy != nil:
    window.fractionalScaleObj = window.globals.fractionalScaleManager.get_fractional_scale(window.surface)
    window.fractionalScaleObj.onPreferred_scale:
      let newScale = max(1'f32, scale.float32 / FractionalScaleDenominator)
      if abs(window.fractionalScaleFactor - newScale) < 0.0001'f32:
        return
      window.fractionalScaleFactor = newScale
      window.applySurfaceScale()
  window.surface.set_buffer_scale(window.bufferScale())
  window.surface.onPreferred_buffer_scale:
    let newScale = max(1'i32, factor)
    if window.bufferScaleFactor == newScale:
      return
    window.bufferScaleFactor = newScale
    window.applySurfaceScale()

  case window.kind
  of WindowWaylandKind.XdgSurface:
    let wantLibdecor = not frameless and
                       window.globals.serverDecorationManager == nil and
                       libdecorAvailable()

    if wantLibdecor:
      when defined(siwin_debug_echoLibdecor): echo "siwin: using libdecor for window decorations (server-side decorations unavailable)"
      window.useLibdecor = true
      window.globals.initLibdecor()

      if window.globals.libdecorCtx == nil:
        when defined(siwin_debug_echoLibdecor): echo "siwin: libdecor context creation failed, falling back to frameless"
        window.useLibdecor = false

    if window.useLibdecor:
      window.libdecorFrameIface = createLibdecorFrameIface()
      GC_ref(window)

      window.libdecorFrame = libdecor_decorate(
        window.globals.libdecorCtx,
        window.surface.proxy.raw,
        window.libdecorFrameIface.addr,
        cast[pointer](window)
      )

      if window.libdecorFrame == nil:
        when defined(siwin_debug_echoLibdecor): echo "siwin: libdecor_decorate failed, falling back to frameless"
        GC_unref(window)
        window.useLibdecor = false

    if window.useLibdecor:
      if class != "":
        window.toplevelSetAppId(class)

      window.setupOpaqueRegion(size, transparent)
      window.m_frameless = false

      if fullscreen:
        libdecor_frame_set_fullscreen(window.libdecorFrame, nil)
        window.m_fullscreen = true

      libdecor_frame_map(window.libdecorFrame)

      # dispatch libdecor to process initial configure
      discard libdecor_dispatch(window.globals.libdecorCtx, 0)

    else:
      # Standard xdg path (no libdecor)
      window.xdgSurface = window.globals.xdgWmBase.get_xdg_surface(window.surface)
      window.xdgToplevel = window.xdgSurface.get_toplevel

      window.xdgSurface.onConfigure:
        window.initialConfigureReceived = true
        window.xdgSurface.ack_configure(serial)
        window.configurePending = false
        redraw window

      window.fullscreen = fullscreen
      window.frameless = frameless

      window.setupOpaqueRegion(size, transparent)

      if class != "":
        window.toplevelSetAppId(class)

      window.xdgToplevel.onClose:
        if window.closeRequestAccepted():
          window.close()

      window.xdgToplevel.onConfigure:
        window.configurePending = true
        window.resize(ivec2(width, height))

        let states = states.toSeq(`XdgToplevel / State`)

        template checkState(state: `XdgToplevel / State`): bool = state in states
        template handleState(k, n, m: untyped) =
          if window.m != checkState(`XdgToplevel / State`.n):
            window.m = checkState(`XdgToplevel / State`.n)
            if window.opened: window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
              window: window, kind: StateBoolChangedEventKind.k, value: window.m, isExternal: true
            )

        handleState maximized, maximized, m_maximized
        handleState fullscreen, fullscreen, m_fullscreen
        handleState focus, activated, m_focused

      if window.globals.plasmaShell != nil:
        window.plasmaSurface = window.globals.plasmaShell.get_surface(window.surface)

  of PopupSurface:
    let parent = window.parentWindow().WindowWayland
    if parent == nil:
      raise ValueError.newException("Wayland popup windows require a parent window")
    let parentXdgSurface = parent.popupParentXdgSurface()
    if parentXdgSurface == nil:
      raise ValueError.newException("Wayland popup parent must expose an xdg_surface")

    window.xdgSurface = window.globals.xdgWmBase.get_xdg_surface(window.surface)
    let positioner = window.createPopupPositioner()
    window.xdgPopup = window.xdgSurface.get_popup(parentXdgSurface, positioner)
    destroy positioner

    window.xdgSurface.onConfigure:
      window.initialConfigureReceived = true
      window.xdgSurface.ack_configure(serial)
      window.configurePending = false
      redraw window

    window.setupOpaqueRegion(size, transparent)
    window.m_frameless = true

    if window.m_popupGrab and window.globals.seat != nil and window.globals.lastSeatEventSerial != 0:
      window.xdgPopup.grab(window.globals.seat, window.globals.lastSeatEventSerial)

    window.xdgPopup.onPopup_done:
      window.notifyPopupDone(PopupDismissReason.pdrCompositorDismissed)
      window.m_closed = true

    window.xdgPopup.onConfigure:
      window.configurePending = true
      # Configured positions are relative to the parent's window geometry.
      window.m_pos = parent.pos + window.reportedPos(ivec2(x, y) - parent.popupFrameOffset())
      window.resize(ivec2(width, height))

  of LayerSurface:
    expectExtension window.globals.layerShell
    window.layerShellSurface = window.globals.layerShell.get_layer_surface(
      window.surface,
      window.screen.output,
      `Zwlr_layer_shell_v1/Layer`(window.layer.int),
      window.namespace.cstring
    )
    window.layerShellSurface.set_size(window.m_size.x.uint32, window.m_size.y.uint32)
    window.redraw()

    window.layerShellSurface.onConfigure:
      window.initialConfigureReceived = true
      window.layerShellSurface.ack_configure(serial)
      window.resize(ivec2(width.int32, height.int32))

    window.layerShellSurface.onClosed:
      window.close()


proc initSoftwareRenderingWindow(
  window: WindowWaylandSoftwareRendering,
  size: IVec2, screen: ScreenWayland,
  fullscreen, frameless, transparent: bool, class: string
) =
  expectExtension window.globals.shm

  window.basicInitWindow size, screen
  
  window.setupWindow fullscreen, frameless, transparent, size, class

  window.buffer = window.globals.create(window.globals.shm, window.bufferSize(size), (if transparent: argb8888 else: xrgb8888), bufferCount = 2)


proc setAnchor*(window: WindowWayland, edge: LayerEdge | seq[LayerEdge]) =
  if window.layerShellSurface == nil:
    raise newException(
      ValueError,
      "Attempt to set surface anchor when layer shell surface hasn't been initialized." &
      "\nHint: Pass `kind` as `WindowWaylandKind.LayerSurface` when constructing this window."
    )
  
  when edge is LayerEdge:
    window.layerShellSurface.set_anchor(
      case edge
      of LayerEdge.Top:
        `Zwlr_layer_surface_v1/Anchor`.top
      of LayerEdge.Left:
        `Zwlr_layer_surface_v1/Anchor`.left
      of LayerEdge.Right:
        `Zwlr_layer_surface_v1/Anchor`.right
      of LayerEdge.Bottom:
        `Zwlr_layer_surface_v1/Anchor`.bottom
    )
  else:
    if edge.len < 2:
      raise newException(ValueError, "Not enough edges provided")

    func convert(x: LayerEdge): `Zwlr_layer_surface_v1/Anchor` {.inline.} =
      case x
      of LayerEdge.Top:
        `Zwlr_layer_surface_v1/Anchor`.top
      of LayerEdge.Left:
        `Zwlr_layer_surface_v1/Anchor`.left
      of LayerEdge.Right:
        `Zwlr_layer_surface_v1/Anchor`.right
      of LayerEdge.Bottom:
        `Zwlr_layer_surface_v1/Anchor`.bottom

    var final = edge[0].uint

    for val in edge[1 ..< edge.len]:
      final = final or val.uint

    window.layerShellSurface.set_anchor(cast[`Zwlr_layer_surface_v1/Anchor`](final))

  window.redraw()

proc setKeyboardInteractivity*(window: WindowWayland, mode: LayerInteractivityMode) =
  if window.layerShellSurface == nil:
    raise newException(
      ValueError,
      "Attempt to set keyboard interactivity when layer shell surface hasn't been initialized." &
      "\nHint: Pass `kind` as `WindowWaylandKind.LayerSurface` when constructing this window."
    )

  window.layerShellSurface.set_keyboard_interactivity(
    case mode
    of LayerInteractivityMode.None:
      `Zwlr_layer_surface_v1/Keyboard_interactivity`.none
    of LayerInteractivityMode.Exclusive:
      `Zwlr_layer_surface_v1/Keyboard_interactivity`.exclusive
    of LayerInteractivityMode.OnDemand:
      `Zwlr_layer_surface_v1/Keyboard_interactivity`.on_demand
  )


proc setExclusiveZone*(window: WindowWayland, zone: int32) =
  if window.layerShellSurface == nil:
    raise newException(
      ValueError,
      "Attempt to set keyboard interactivity when layer shell surface hasn't been initialized." &
      "\nHint: Pass `kind` as `WindowWaylandKind.LayerSurface` when constructing this window."
    )

  window.layerShellSurface.set_exclusive_zone(zone)


proc setMargins*(window: WindowWayland, margins: LayerSurfaceMargins) =
  if window.layerShellSurface == nil:
    raise newException(
      ValueError,
      "Attempt to set margins when layer shell surface hasn't been initialized." &
      "\nHint: Construct this window as a Wayland layer surface."
    )

  window.layerShellSurface.set_margin(
    margins.top, margins.right, margins.bottom, margins.left
  )


proc constructClipboardContent*(
  data: sink string, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  case kind
  of ClipboardContentKind.text:
    result = ClipboardContent(kind: ClipboardContentKind.text, text: data)
  
  of ClipboardContentKind.files:
    let uris = data.splitLines
    var files: seq[string]
    
    for uri in uris:
      let uri = parseUri(uri)
      if uri.scheme == "file":
        files.add uri.path.decodeUrl
    
    result = ClipboardContent(kind: ClipboardContentKind.files, files: files)
  
  of ClipboardContentKind.other:
    result = ClipboardContent(kind: ClipboardContentKind.other, mimeType: mimeType, data: data)


proc toString*(
  content: ClipboardConvertableContent, targetType: string
): string =
  var conv: ClipboardContentConverter
  for cv in content.converters:
    case cv.kind
    of ClipboardContentKind.text:
      if targetType in ["UTF8_STRING", "STRING", "TEXT", "text/plain", "text/plain;charset=utf-8"]:
        conv = cv
        break
    
    of ClipboardContentKind.files:
      if targetType in ["text/uri-list"]:
        conv = cv
        break
    
    of ClipboardContentKind.other:
      if targetType == cv.mimeType:
        conv = cv
        break
  
  if conv.f == nil:
    return ""

  var content = conv.f(content.data, conv.kind, conv.mimeType)

  case conv.kind
  of ClipboardContentKind.text:
    result = content.text
  
  of ClipboardContentKind.files:
    result = content.files.mapIt($Uri(scheme: "file", path: it.encodeUrl(usePlus=false))).join("\n")
  
  of ClipboardContentKind.other:
    result = content.data



method content*(
  clipboard: ClipboardWayland, kind: ClipboardContentKind, mimeType: string = "text/plain"
): ClipboardContent =
  clipboard.globals.initDataDeviceManagerEvents()
  
  var mimeType =
    case kind
    of ClipboardContentKind.text:
      if "text/plain;charset=utf-8" in clipboard.availableMimeTypes: "text/plain;charset=utf-8"
      elif "UTF8_STRING" in clipboard.availableMimeTypes: "UTF8_STRING"
      elif "STRING" in clipboard.availableMimeTypes: "STRING"
      elif "TEXT" in clipboard.availableMimeTypes: "TEXT"
      else: "text/plain"
    
    of ClipboardContentKind.files:
      "text/uri-list"
    
    of ClipboardContentKind.other:
      mimeType

  if mimeType notin clipboard.availableMimeTypes:
    return constructClipboardContent("", kind, mimeType)


  if clipboard == clipboard.globals.primaryClipboard.ClipboardWayland:
    if clipboard.globals.current_selection_data_offer == nil:
      # Compositors are not required to always send us a fresh selection offer
      # for our own clipboard content. Fall back to local converters when possible.
      if clipboard.userContent.converters.len > 0:
        return constructClipboardContent(clipboard.userContent.toString(mimeType), kind, mimeType)
      return constructClipboardContent("", kind, mimeType)

    var fds: array[2, FileHandle]  # [0] - read, [1] - write
    if pipe(fds) < 0:  #? use O_NONBLOCK?
      raiseOSError(osLastError())

    clipboard.globals.current_selection_data_offer.receive(mimeType.cstring, fds[1])
    discard close fds[1]

    discard wl_display_roundtrip clipboard.globals.display.raw

    var data: string
    var cbuffer: array[1024, char]

    while true:
      let c = read(fds[0], cbuffer[0].addr, cbuffer.len)
      if c <= 0:
        break
      for i in 0..<c.int:
        data.add cbuffer[i]

    discard close fds[0]

    return constructClipboardContent(data, kind, mimeType)


method content*(
  clipboard: ClipboardWaylandDnd, kind: ClipboardContentKind, mimeType: string = "text/plain"
): ClipboardContent =
  var mimeType =
    case kind
    of ClipboardContentKind.text:
      if "text/plain;charset=utf-8" in clipboard.availableMimeTypes: "text/plain;charset=utf-8"
      elif "UTF8_STRING" in clipboard.availableMimeTypes: "UTF8_STRING"
      elif "STRING" in clipboard.availableMimeTypes: "STRING"
      elif "TEXT" in clipboard.availableMimeTypes: "TEXT"
      else: "text/plain"

    of ClipboardContentKind.files:
      "text/uri-list"

    of ClipboardContentKind.other:
      mimeType

  if mimeType notin clipboard.availableMimeTypes:
    return constructClipboardContent("", kind, mimeType)

  if clipboard.globals.current_dnd_data_offer == nil:
    return constructClipboardContent("", kind, mimeType)

  var fds: array[2, FileHandle]
  if pipe(fds) < 0:
    raiseOSError(osLastError())

  clipboard.globals.current_dnd_data_offer.receive(mimeType.cstring, fds[1])
  discard close fds[1]

  discard wl_display_flush clipboard.globals.display.raw

  var data: string
  var cbuffer: array[1024, char]

  while true:
    let c = read(fds[0], cbuffer[0].addr, cbuffer.len)
    if c <= 0: break
    for i in 0..<c.int:
      data.add cbuffer[i]

  discard close fds[0]

  return constructClipboardContent(data, kind, mimeType)


method `content=`*(clipboard: ClipboardWayland, content: ClipboardConvertableContent) =
  clipboard.globals.initDataDeviceManagerEvents()
  clipboard.userContent = content

  if clipboard.dataSource != nil:
    destroy clipboard.dataSource
  
  if content.converters.len != 0:
    clipboard.dataSource = clipboard.globals.dataDeviceManager.create_data_source()

    var offeredMimeTypes: seq[string]
    proc incl(arr: var seq[string], item: string) =
      if item notin arr:
        arr.add item

    for cv in content.converters:
      case cv.kind
      of ClipboardContentKind.text:
        offeredMimeTypes.incl "text/plain;charset=utf-8"
        offeredMimeTypes.incl "UTF8_STRING"
        offeredMimeTypes.incl "STRING"
        offeredMimeTypes.incl "TEXT"
        offeredMimeTypes.incl "text/plain"

      of ClipboardContentKind.files:
        offeredMimeTypes.incl "text/uri-list"
      
      of ClipboardContentKind.other:
        offeredMimeTypes.incl cv.mimeType
    
    if offeredMimeTypes.len > 0:
      for mimeType in offeredMimeTypes:
        clipboard.dataSource.offer(mimeType.cstring)
    
    clipboard.dataSource.onSend:
      let data = content.toString($mimeType)

      discard write(fd, data.cstring, data.len)
      discard close fd

  else:
    if clipboard.dataSource != nil:
      clipboard.dataSource.proxy.raw = nil

  if clipboard == clipboard.globals.primaryClipboard.CLipboardWayland and clipboard.globals.dataDevice != nil:
    clipboard.globals.dataDevice.set_selection(clipboard.dataSource, clipboard.globals.lastSeatEventSerial)
  
  discard wl_display_roundtrip clipboard.globals.display.raw


proc configureSurface*(window: WindowWayland) =
  ## Commit the role setup and wait for the compositor's initial configure.
  ##
  ## An xdg_surface must acknowledge its initial configure before a renderer
  ## attaches its first buffer. Vulkan renderers may create and present a
  ## swapchain before the caller reaches `firstStep`, so Vulkan window setup
  ## calls this before exposing the surface.
  window.surface.commit()
  while true:
    if window.globals.libdecorCtx != nil:
      discard libdecor_dispatch(window.globals.libdecorCtx, 0)
    let eventCount = wl_display_roundtrip(window.globals.display.raw)
    if eventCount < 0:
      raise newException(RoundtripFailed, "wl_display_roundtrip() returned " & $eventCount)
    if window.initialConfigureReceived:
      break
    if window.m_closed:
      # The compositor dismissed the popup (popup_done) before configuring it,
      # for example after rejecting its grab; it will never be configured.
      break


method firstStep*(window: WindowWayland, makeVisible = true) =
  if makeVisible:
    window.visible = true

  # window.m_pos = window.handle.geometry.pos
  # window.mouse.pos = cursor().pos - window.m_pos

  window.configureSurface()

  # resizes dispatched by the initial configure above were applied silently
  # (initialResizeEventSent was false), so report the resulting size once here
  window.initialResizeEventSent = true
  if window.opened: window.eventsHandler.onResize.pushEvent ResizeEvent(window: window, size: window.size, initial: true)
  window.lastTickTime = getMonoTime()
  redraw window


method serviceWindow*(window: WindowWayland) =
  ## Run one nonblocking per-window tick and presentation pass.

  template closeIfNeeded =
    if window.closeRequested:
      # The close request was deferred from libdecor's callback; review it now,
      # outside the compositor's frame commit. Clear it before consulting the
      # handler: a handler that pumps the window loop re-enters serviceWindow()
      # and must not redispatch the same request.
      window.closeRequested = false
      if window.closeRequestAccepted():
        window.close()
        return
    if window.m_closed:
      window.pushCloseEvent()
      release window
      return

  closeIfNeeded()

  # repeat keys if needed
  if (
    window.globals.seat_keyboard_repeatSettings.rate > 0 and
    window.lastPressedRawKeyDown
  ):
    let repeatStartTime = window.lastPressedKeyTime + initDuration(milliseconds = window.globals.seat_keyboard_repeatSettings.delay)
    let nows = getMonoTime()
    let interval = initDuration(milliseconds = max(1'i64, (1000 div window.globals.seat_keyboard_repeatSettings.rate).int64))

    if repeatStartTime <= nows and window.lastKeyRepeatedTime < repeatStartTime - interval:
      window.lastKeyRepeatedTime = repeatStartTime - interval
    
    while repeatStartTime <= nows and window.lastKeyRepeatedTime + interval <= nows:
      window.lastKeyRepeatedTime = window.lastKeyRepeatedTime + interval

      let repeatedKey = waylandKeyToKey(window.lastPressedRawKeycode)
      var repeatedText = waylandKeyToString(window.lastPressedRawKeycode)
      if ModifierKey.control in window.keyboard.modifiers:
        repeatedText = ""
      if repeatedText.len == 1 and repeatedText[0] < 32.char:
        repeatedText = ""

      if repeatedKey != Key.unknown and window.keyboard.pressed.contains(repeatedKey):
        window.keyboard.pressed.excl repeatedKey
        window.refreshKeyboardModifiers()
        if window.opened: window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: repeatedKey, pressed: false, repeated: true, modifiers: window.keyboard.modifiers
        )
        window.keyboard.pressed.incl repeatedKey
        window.refreshKeyboardModifiers()
        if window.opened: window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: repeatedKey, pressed: true, repeated: true, modifiers: window.keyboard.modifiers
        )

      if repeatedText != "":
        window.lastTextEntered = repeatedText
        if window.opened: window.eventsHandler.onTextInput.pushEvent TextInputEvent(
          window: window, text: repeatedText, repeated: true
        )

    window.globals.repeatWakeDeadline =
      if nows < repeatStartTime: repeatStartTime
      else: window.lastKeyRepeatedTime + interval
    window.globals.repeatWakeWindow = window
  elif window.globals.repeatWakeWindow == window:
    window.globals.repeatWakeDeadline = MonoTime.default
    window.globals.repeatWakeWindow = nil

  let nows = getMonoTime()
  if window.opened: window.eventsHandler.onTick.pushEvent TickEvent(window: window, deltaTime: nows - window.lastTickTime)
  closeIfNeeded()
  window.lastTickTime = nows

  # A resize handler may pump the event loop before the final configure is acknowledged.
  if window.redrawRequested and not window.m_renderingResize and
      not window.dispatchingRender and
      not (window.m_rendersResizeSynchronously and window.configurePending):
    window.redrawRequested = false

    if window.m_visible:
      window.m_renderingResize = window.resizeRenderPending
      window.resizeRenderPending = false
      try:
        if window.opened: window.dispatchWindowRender()
        closeIfNeeded()
        # A resize during onRender leaves the new buffer for the next render.
        if not window.resizeRenderPending:
          window.swapBuffers()
        discard wl_display_flush window.globals.display.raw
      finally:
        window.m_renderingResize = false


method step*(window: WindowWayland) =
  let globals = window.globals
  discard globals.waitEvents(initDuration(milliseconds = 1))
  window.serviceWindow()


proc newSoftwareRenderingWindowWayland*(
  globals: SiwinGlobalsWayland,
  size = ivec2(1280, 720),
  title = "",
  screen: ScreenWayland,
  resizable = true,
  fullscreen = false,
  frameless = false,
  transparent = false,

  class = "", # application ID; defaults to title
): WindowWaylandSoftwareRendering =
  new result
  result.globals = globals
  result.softwarePresentEnabled = true
  result.initSoftwareRenderingWindow(size, screen, fullscreen, frameless, transparent, (if class == "": title else: class))
  result.title = title
  if not resizable: result.resizable = false

proc initLayerSurfaceWindow*(
  window: WindowWayland,
  size: IVec2,
  screen: ScreenWayland,
  config: LayerSurfaceConfig,
  transparent: bool,
  class: string,
) =
  window.kind = WindowWaylandKind.LayerSurface
  window.layer = Layer(config.layer.ord)
  window.namespace = config.namespace
  window.basicInitWindow(size, screen)
  window.setupWindow(
    fullscreen = false,
    frameless = true,
    transparent = transparent,
    size = size,
    class = class,
  )

  var anchors: uint32
  for anchor in config.anchors:
    anchors = anchors or (1'u32 shl anchor.ord)
  window.layerShellSurface.set_anchor(
    cast[`Zwlr_layer_surface_v1/Anchor`](anchors)
  )
  window.setMargins(config.margins)
  window.setExclusiveZone(config.exclusiveZone)
  window.setKeyboardInteractivity(
    LayerInteractivityMode(config.keyboardMode.ord)
  )

  let
    requestedWidth =
      if {lsaLeft, lsaRight} <= config.anchors: 0'u32 else: size.x.uint32
    requestedHeight =
      if {lsaTop, lsaBottom} <= config.anchors: 0'u32 else: size.y.uint32
  window.layerShellSurface.set_size(requestedWidth, requestedHeight)

proc newSoftwareRenderingLayerSurfaceWindowWayland*(
    globals: SiwinGlobalsWayland,
    size = ivec2(1280, 32),
    title = "",
    screen: ScreenWayland,
    config: LayerSurfaceConfig,
    transparent = false,
): WindowWaylandSoftwareRendering =
  ## Creates a software-rendered window backed by a Wayland layer-shell surface.
  ##
  ## `config` controls the layer, anchors, margins, exclusive zone, keyboard
  ## interactivity, and namespace. Anchoring to both horizontal or both vertical
  ## edges lets the compositor determine that dimension; otherwise `size` is
  ## requested. When `transparent` is enabled, the backing buffer includes an
  ## alpha channel.
  ##
  ## Raises `WaylandExtensionNotFound` when a required Wayland extension is
  ## unavailable.
  new result
  result.globals = globals
  result.softwarePresentEnabled = true
  expectExtension result.globals.shm
  result.initLayerSurfaceWindow(size, screen, config, transparent, title)
  result.buffer = result.globals.create(
    result.globals.shm,
    result.bufferSize(size),
    (if transparent: argb8888 else: xrgb8888),
    bufferCount = 2,
  )
  result.title = title

proc newPopupWindowWayland*(
    globals: SiwinGlobalsWayland,
    parent: WindowWayland,
    placement: PopupPlacement,
    transparent = false,
    grab = true,
): WindowWaylandSoftwareRendering =
  if parent == nil:
    raise ValueError.newException("Popup windows require a parent window")
  # Validate before setupWindow creates and registers a surface, so a refused
  # popup leaves nothing behind.
  if parent.popupParentXdgSurface() == nil:
    raise ValueError.newException("Wayland popup parent must expose an xdg_surface")
  let logicalPopupSize = parent.toLogicalSize(placement.popupSize())
  new result
  result.globals = globals
  result.softwarePresentEnabled = true
  result.kind = WindowWaylandKind.PopupSurface
  result.basicInitWindow(logicalPopupSize, globals.defaultScreenWayland())
  result.initPopupState(parent, placement, grab)
  result.m_size = logicalPopupSize
  result.setupWindow(
    fullscreen = false,
    frameless = true,
    transparent = transparent,
    size = logicalPopupSize,
    class = "",
  )
  result.buffer = result.globals.create(
    result.globals.shm,
    result.bufferSize(logicalPopupSize),
    (if transparent: argb8888 else: xrgb8888),
    bufferCount = 2,
  )
  result.pos = parent.pos + placement.popupRelativePos()
  result.visible = true

proc setSoftwarePresentEnabled*(window: WindowWaylandSoftwareRendering, enabled: bool) =
  window.softwarePresentEnabled = enabled

export Layer, LayerEdge, LayerInteractivityMode
