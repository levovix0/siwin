import std/[times, monotimes, importutils, strformat, sequtils, os, options, tables, uri, strutils, dynlib]
from std/posix import
  TPollfd, Tnfds, POLLIN, POLLERR, POLLHUP, POLLNVAL, EINTR, errno, poll
import pkg/[vmath, chroma]
import ../../[colorutils, siwindefs]
import ../any/[window, clipboards]
import ../any/window as anyWindow
import ../any/[windowUtils]
import ./[siwinGlobals, x11api]
import ./x11api as x

when defined(android):
  {.error: "x11 backend is not supported on android, do not import it".}

{.experimental: "overloadableEnums".}

privateAccess anyWindow.Window

type
  GraphicsContext = object
    gc: GC
    gcv: XGCValues

  XSyncValue = object
    hi: int32
    lo: uint32
  
  XSyncCounter* = distinct XID

  SyncState* = enum
    none
    syncRecieved
    syncAndConfigureRecieved


  CursorImage = object
    ver: uint32
    normalSize: uint32
    size: IVec2
    origin: IVec2
    delay: uint32
    pixels: pointer  # argb
  

  ScreenX11* = ref object of anyWindow.Screen
    id: cint
    handle: PScreen


  ClipboardX11* = ref object of Clipboard
    attachedToWindow {.cursor.}: WindowX11
    selectionAtom: Atom
    m_data: Option[string]
    m_dataIsValid: bool
    m_userContent: ClipboardConvertableContent


  WindowX11* = ref WindowX11Obj
  WindowX11Obj* = object of anyWindow.Window
    globals: SiwinGlobalsX11
    handle: x.Window
    screen: cint
    xIcon: Pixmap
    xIconMask: Pixmap
    xInContext: XIC
    xInMethod: XIM
    xCursor: x.Cursor
    xSyncCounter: XSyncCounter
    xExtendedSyncCounter: XSyncCounter
    syncState: SyncState
    extendedSyncRequest: bool
    lastSync: XSyncValue

    lastClickTime: MonoTime
    doubleClickHandled: bool

    temporaryCursor: Option[BuiltinCursor]
      # used to emulate window title and border cursor changes
    
    dragSourceWindow: x.Window
    dragPositionTimestamp: x.Time
    lastDragStatus: DragStatus
    dragStatusSent: bool
    prevEventIsKeyUpRepeated: bool

    closeEventSent: bool
    
    isBeengInteractivelyResizedOrMoved: bool
  
  WindowX11SoftwareRendering* = ref WindowX11SoftwareRenderingObj
  WindowX11SoftwareRenderingObj* = object of WindowX11
    gc: GraphicsContext
    pixels: pointer
    softwarePresentEnabled*: bool

  PXineramaScreenInfo = ptr XineramaScreenInfo
  XineramaScreenInfo = object
    screen_number: cint
    x_org: int16
    y_org: int16
    width: int16
    height: int16

  XineramaIsActiveProc = proc(dpy: PDisplay): XBool {.cdecl, raises: [].}
  XineramaQueryScreensProc = proc(dpy: PDisplay, number: Pcint): PXineramaScreenInfo {.cdecl, raises: [].}

var
  xineramaLib: LibHandle
  xineramaLoadAttempted = false
  xineramaIsActiveProc: XineramaIsActiveProc
  xineramaQueryScreensProc: XineramaQueryScreensProc

proc nativeDisplayHandle*(window: WindowX11): pointer =
  cast[pointer](window.globals.display)

proc nativeWindowHandle*(window: WindowX11): uint64 =
  cast[uint64](window.handle)

proc xineramaAvailable(): bool =
  if xineramaLoadAttempted:
    return xineramaLib != nil and xineramaIsActiveProc != nil and xineramaQueryScreensProc != nil

  xineramaLoadAttempted = true
  for libname in ["libXinerama.so.1", "libXinerama.so"]:
    xineramaLib = loadLib(libname)
    if xineramaLib != nil:
      break

  if xineramaLib == nil:
    return false

  xineramaIsActiveProc = cast[XineramaIsActiveProc](symAddr(xineramaLib, "XineramaIsActive"))
  xineramaQueryScreensProc = cast[XineramaQueryScreensProc](symAddr(xineramaLib, "XineramaQueryScreens"))
  xineramaIsActiveProc != nil and xineramaQueryScreensProc != nil

const libXExt* =
  when defined(macosx):
    "libXext.dylib"
  else:
    "libXext.so(|.6)"

const libXCursor* = "libXcursor.so(|.1)"

siwin_loadDynlibIfExists libXextHandle:
  proc XSyncQueryExtension(d: ptr Display, vEv, vEr: ptr cint): XBool {.raises: [].}
  proc XSyncInitialize(d: ptr Display, verMaj, verMin: ptr cint): cint {.raises: [].}
  proc XSyncCreateCounter(d: ptr Display, v: XSyncValue): XSyncCounter {.raises: [].}
  proc XSyncDestroyCounter(d: ptr Display, c: XSyncCounter): cint {.raises: [].}
  proc XSyncSetCounter(d: ptr Display, c: XSyncCounter; v: XSyncValue): cint {.raises: [].}

siwin_loadDynlibIfExists libXcursorHandle:
  proc XcursorImageLoadCursor(d: ptr Display, image: ptr CursorImage): x.Cursor {.raises: [].}


proc xkeyToKey(sym: KeySym): Key =
  case sym
  of XK_Shift_L:      Key.lshift
  of XK_Shift_R:      Key.rshift
  of XK_Control_L:    Key.lcontrol
  of XK_Control_R:    Key.rcontrol
  of XK_Alt_L:        Key.lalt
  of XK_Alt_R:        Key.ralt
  of XK_Super_L:      Key.lsystem
  of XK_Super_R:      Key.rsystem
  of XK_Menu:         Key.menu
  of XK_Escape:       Key.escape
  of XK_semicolon:    Key.semicolon
  of XK_slash:        Key.slash
  of XK_equal:        Key.equal
  of XK_minus:        Key.minus
  of XK_bracketleft:  Key.lbracket
  of XK_bracketright: Key.rbracket
  of XK_comma:        Key.comma
  of XK_period:       Key.dot
  of XK_apostrophe:   Key.quote
  of XK_backslash:    Key.backslash
  of XK_grave:        Key.tilde
  of XK_space:        Key.space
  of XK_Return:       Key.enter
  of XK_KP_Enter:     Key.enter
  of XK_BackSpace:    Key.backspace
  of XK_Tab:          Key.tab
  of XK_Prior:        Key.page_up
  of XK_Next:         Key.page_down
  of XK_End:          Key.End
  of XK_Home:         Key.home
  of XK_Insert:       Key.insert
  of XK_Delete:       Key.del
  of XK_KP_Add:       Key.add
  of XK_KP_Subtract:  Key.subtract
  of XK_KP_Multiply:  Key.multiply
  of XK_KP_Divide:    Key.divide
  of XK_Caps_Lock:    Key.capsLock
  of XK_Num_Lock:     Key.numLock
  of XK_Scroll_Lock:  Key.scrollLock
  of XK_Print:        Key.printScreen
  of XK_KP_Separator: Key.npadDot
  of XK_Pause:        Key.pause
  of XK_F1:           Key.f1
  of XK_F2:           Key.f2
  of XK_F3:           Key.f3
  of XK_F4:           Key.f4
  of XK_F5:           Key.f5
  of XK_F6:           Key.f6
  of XK_F7:           Key.f7
  of XK_F8:           Key.f8
  of XK_F9:           Key.f9
  of XK_F10:          Key.f10
  of XK_F11:          Key.f11
  of XK_F12:          Key.f12
  of XK_F13:          Key.f13
  of XK_F14:          Key.f14
  of XK_F15:          Key.f15
  of XK_Left:         Key.left
  of XK_Right:        Key.right
  of XK_Up:           Key.up
  of XK_Down:         Key.down
  of XK_KP_Insert:    Key.npad0
  of XK_KP_End:       Key.npad1
  of XK_KP_Down:      Key.npad2
  of XK_KP_Page_Down: Key.npad3
  of XK_KP_Left:      Key.npad4
  of XK_KP_Begin:     Key.npad5
  of XK_KP_Right:     Key.npad6
  of XK_KP_Home:      Key.npad7
  of XK_KP_Up:        Key.npad8
  of XK_KP_Page_Up:   Key.npad9
  of XK_a:            Key.a
  of XK_b:            Key.b
  of XK_c:            Key.c
  of XK_d:            Key.d
  of XK_e:            Key.e
  of XK_f:            Key.f
  of XK_g:            Key.g
  of XK_h:            Key.h
  of XK_i:            Key.i
  of XK_j:            Key.j
  of XK_k:            Key.k
  of XK_l:            Key.l
  of XK_m:            Key.m
  of XK_n:            Key.n
  of XK_o:            Key.o
  of XK_p:            Key.p
  of XK_q:            Key.q
  of XK_r:            Key.r
  of XK_s:            Key.s
  of XK_t:            Key.t
  of XK_u:            Key.u
  of XK_v:            Key.v
  of XK_w:            Key.w
  of XK_x:            Key.x
  of XK_y:            Key.y
  of XK_z:            Key.z
  of XK_0:            Key.n0
  of XK_1:            Key.n1
  of XK_2:            Key.n2
  of XK_3:            Key.n3
  of XK_4:            Key.n4
  of XK_5:            Key.n5
  of XK_6:            Key.n6
  of XK_7:            Key.n7
  of XK_8:            Key.n8
  of XK_9:            Key.n9
  else:               Key.unknown

proc modifiersFromPressedKeys(keys: set[Key]): set[ModifierKey] =
  if (keys * {Key.lshift, Key.rshift}).len != 0:
    result.incl ModifierKey.shift
  if (keys * {Key.lcontrol, Key.rcontrol}).len != 0:
    result.incl ModifierKey.control
  if (keys * {Key.lalt, Key.ralt, Key.level3_shift, Key.level5_shift}).len != 0:
    result.incl ModifierKey.alt
  if (keys * {Key.lsystem, Key.rsystem}).len != 0:
    result.incl ModifierKey.system

proc modifiersFromStateMask(stateMask: cuint): set[ModifierKey] =
  if (stateMask and ShiftMask.cuint) != 0:
    result.incl ModifierKey.shift
  if (stateMask and ControlMask.cuint) != 0:
    result.incl ModifierKey.control
  if (stateMask and Mod1Mask.cuint) != 0:
    result.incl ModifierKey.alt
  if (stateMask and Mod4Mask.cuint) != 0:
    result.incl ModifierKey.system
  if (stateMask and LockMask.cuint) != 0:
    result.incl ModifierKey.capsLock
  if (stateMask and Mod2Mask.cuint) != 0:
    result.incl ModifierKey.numLock

proc refreshKeyboardModifiers(window: WindowX11) =
  var rootWindow = window.globals.display.DefaultRootWindow
  var childWindow: x.Window
  var rootX, rootY: cint
  var windowX, windowY: cint
  var stateMask: cuint
  let pointerKnown = window.globals.display.XQueryPointer(
    rootWindow, rootWindow.addr, childWindow.addr,
    rootX.addr, rootY.addr, windowX.addr, windowY.addr, stateMask.addr
  ) != 0

  var modifiers = modifiersFromPressedKeys(window.keyboard.pressed)
  if pointerKnown:
    modifiers = modifiers + modifiersFromStateMask(stateMask)
  window.keyboard.modifiers = modifiers


proc newClientMessage[T](globals: SiwinGlobalsX11, window: x.Window, messageKind: Atom, data: openarray[T], serial: int = 0, sendEvent: bool = false): XEvent =
  result.theType = ClientMessage
  result.xclient.messageType = messageKind
  if data.len * T.sizeof > XClientMessageData.sizeof:
    raise ValueError.newException(&"to much data in client message (>{XClientMessageData.sizeof} bytes)")
  if data.len != 0:
    copyMem(result.xclient.data.addr, data[0].addr, data.len * T.sizeof)
  result.xclient.format = case T.sizeof
    of 1: 8
    of 2: 16
    of 4: 32
    of 8: 32
    else: 8
  result.xclient.window = window
  result.xclient.display = globals.display
  result.xclient.serial = serial.culong
  result.xclient.sendEvent = sendEvent.XBool

proc geometry(globals: SiwinGlobalsX11, xwin: x.Window): tuple[root: x.Window; pos: IVec2; size: IVec2; borderW: int, depth: int] =
  var
    root: x.Window
    x, y: cint
    w, h: cuint
    borderW: cuint
    depth: cuint
  discard globals.display.XGetGeometry(xwin, root.addr, x.addr, y.addr, w.addr, h.addr, borderW.addr, depth.addr)
  (root, ivec2(x.int32, y.int32), ivec2(w.int32, h.int32), borderW.int, depth.int)

proc absolutePos*(globals: SiwinGlobalsX11, xwin: x.Window): IVec2 =
  let geom = globals.geometry(xwin)
  var
    child: x.Window
    rootX, rootY: cint
  discard globals.display.XTranslateCoordinates(
    xwin,
    geom.root,
    0,
    0,
    rootX.addr,
    rootY.addr,
    child.addr,
  )
  ivec2(rootX.int32, rootY.int32)

proc popupConstraintBounds*(globals: SiwinGlobalsX11, anchorPos: IVec2): tuple[pos, size: IVec2] =
  result = (ivec2(0, 0), globals.geometry(globals.display.DefaultRootWindow).size)

  if not xineramaAvailable():
    return

  if xineramaIsActiveProc(globals.display) == 0:
    return

  var screenCount: cint
  let screens = xineramaQueryScreensProc(globals.display, screenCount.addr)
  if screens == nil or screenCount <= 0:
    return
  defer:
    discard XFree(screens)

  for i in 0 ..< screenCount:
    let screen = cast[ptr UncheckedArray[XineramaScreenInfo]](screens)[i]
    let pos = ivec2(screen.x_org.int32, screen.y_org.int32)
    let size = ivec2(screen.width.int32, screen.height.int32)
    if anchorPos.x >= pos.x and anchorPos.x < pos.x + size.x and
        anchorPos.y >= pos.y and anchorPos.y < pos.y + size.y:
      return (pos, size)

proc asXImage(globals: SiwinGlobalsX11, data: pointer, size: IVec2, transparent = false): XImage = XImage(
  width: cint size.x,
  height: cint size.y,
  depth: if transparent: 32 else: 24,
  bitsPerPixel: 32,
  format: ZPixmap,
  data: cast[cstring](data),
  byteOrder: LSBFirst,
  bitmapUnit: globals.display.BitmapUnit,
  bitmapBitOrder: LSBFirst,
  bitmapPad: 32,
  bytesPerLine: cint size.x * uint32.sizeof
)

proc cursor(globals: SiwinGlobalsX11): tuple[pos: IVec2; root, child: x.Window; winX, winY: int; mask: uint; exists: bool] =
  ## find cursor and return where it is
  var
    root, child: x.Window
    x, y: cint
    winX, winY: cint
    mask: cuint
  for i in 0..globals.display.ScreenCount:
    if globals.display.XQueryPointer(
      globals.display.XRootWindow(i), root.addr, child.addr, x.addr, y.addr, winX.addr, winY.addr, mask.addr
    ) != 0:
      return (ivec2(x.int32, y.int32), root, child, winX.int, winY.int, mask.uint, true)


method beginSwapBuffers(window: WindowX11) {.base.} = discard
method endSwapBuffers(window: WindowX11) {.base.} = discard


proc screenCountX11*(globals: SiwinGlobalsX11): int32 =
  globals.display.ScreenCount.int32

proc screenX11*(globals: SiwinGlobalsX11, number: int32): ScreenX11 =
  new result
  if number notin 0..<globals.screenCountX11: raise IndexDefect.newException(&"screen {number} doesn't exist")
  result.id = number.cint
  result.handle = globals.display.ScreenOfDisplay(result.id)

proc defaultScreenX11*(globals: SiwinGlobalsX11): ScreenX11 =
  globals.screenX11(globals.display.DefaultScreen.int32)

method number*(screen: ScreenX11): int32 = screen.id

method width*(screen: ScreenX11): int32 = screen.handle.width.int32
method height*(screen: ScreenX11): int32 = screen.handle.height.int32


proc `=destroy`(window: WindowX11Obj) {.siwin_destructor.} =
  discardRenderFrame(window.addr[].m_frame)
  template destroy(x, f) =
    if x != typeof(x).default:
      f

  destroy window.xInContext: XDestroyIC window.xInContext
  destroy window.xInMethod:  discard XCloseIM window.xInMethod
  destroy window.xCursor:    discard window.globals.display.XFreeCursor window.xCursor
  destroy window.xIcon:      discard window.globals.display.XFreePixmap window.xIcon
  destroy window.xIconMask:  discard window.globals.display.XFreePixmap window.xIconMask
  destroy window.handle:     discard window.globals.display.XDestroyWindow window.handle
  
  if XSyncDestroyCounter != nil:
    if window.xSyncCounter.int != 0:
      discard window.globals.display.XSyncDestroyCounter(window.xSyncCounter)
    if window.xExtendedSyncCounter.int != 0:
      discard window.globals.display.XSyncDestroyCounter(window.xExtendedSyncCounter)

proc `=trace`(x: var WindowX11SoftwareRenderingObj, env: pointer) =
  #? for some reason, without this, nim produces invalid C code for =trace implementation
  `=trace`(cast[ptr WindowX11Obj](x.addr)[], env)

proc `=destroy`(x: WindowX11SoftwareRenderingObj) {.siwin_destructor.} =
  if x.gc.gc != nil:
    discard x.globals.display.XFreeGC(x.gc.gc)
  
  if x.pixels != nil:
    dealloc(x.pixels)
  
  `=destroy`(cast[ptr WindowX11Obj](x.addr)[])


proc pushEvent[T](event: proc(e: T), args: T) =
  if event != nil: event(args)

proc pushCloseEvent(window: WindowX11) =
  if window.closeEventSent:
    return
  window.closeEventSent = true
  window.eventsHandler.onClose.pushEvent CloseEvent(window: window)

proc resizePixelBuffer(window: WindowX11SoftwareRendering, size: IVec2) =
  window.pixels = window.pixels.realloc(size.x * size.y * Color32bit.sizeof)

proc basicInitWindow*(window: WindowX11; size: IVec2; screen: ScreenX11) =
  window.screen = screen.id
  window.m_size = size

  window.m_focused = true

proc publishSyncCounters(window: WindowX11) =
  var counters = [window.xSyncCounter, window.xExtendedSyncCounter]
  discard window.globals.display.XChangeProperty(
    window.handle, window.globals.atoms.netWmSyncRequestCounter, XaCardinal, 32,
    PropModeReplace, cast[PCUchar](counters[0].addr),
    (if window.xExtendedSyncCounter.int != 0: 2 else: 1)
  )

method `rendersResizeSynchronously=`*(window: WindowX11, v: bool) =
  window.m_rendersResizeSynchronously = v
  # The second counter lets a compositor keep displaying the old pixmap until
  # the frame for the configured size has been presented. Keep servicing it
  # once advertised, including if the caller switches rendering modes later.
  if v and not window.closed and window.xSyncCounter.int != 0 and
      window.xExtendedSyncCounter.int == 0:
    window.xExtendedSyncCounter =
      window.globals.display.XSyncCreateCounter(XSyncValue())
    window.publishSyncCounters()

proc setupWindow*(window: WindowX11, fullscreen, frameless: bool, class: string) =
  window.globals.windows[window.handle.uint] = window
  discard window.globals.display.XSelectInput(
    window.handle,
    ExposureMask or KeyPressMask or KeyReleaseMask or PointerMotionMask or ButtonPressMask or
    ButtonReleaseMask or StructureNotifyMask or EnterWindowMask or LeaveWindowMask or FocusChangeMask
  )

  window.m_fullscreen = fullscreen
  if fullscreen:
    var state = [window.globals.atoms.netWmStateFullscreen]
    discard window.globals.display.XChangeProperty(
      window.handle, window.globals.atoms.netWmState, XaAtom, 32, PropModeReplace, cast[PCUchar](state[0].addr), state.len.cint
    )
    window.m_size = window.globals.screenX11(window.screen).size

  var protocols = [window.globals.atoms.wmDeleteWindow, window.globals.atoms.netWmSyncRequest]
  discard window.globals.display.XSetWMProtocols(window.handle, protocols[0].addr, protocols.len.cint)

  window.xinMethod = window.globals.display.XOpenIM(nil, nil, nil)
  if window.xinMethod != nil:
    window.xinContext = window.xinMethod.XCreateIC(
      XNClientWindow, window.handle, XNFocusWindow, window.handle, XnInputStyle, XimPreeditNothing or XimStatusNothing, nil
    )
  
  window.frameless = frameless

  # init sync counter
  block xsync:
    var vEv, vEr: cint
    if XSyncQueryExtension != nil and XSyncInitialize != nil and
        XSyncCreateCounter != nil and XSyncDestroyCounter != nil and
        XSyncSetCounter != nil and
        window.globals.display.XSyncQueryExtension(vEv.addr, vEr.addr) != 0:
      var vMaj, vMin: cint
      discard window.globals.display.XSyncInitialize(vMaj.addr, vMin.addr)
      window.xSyncCounter = window.globals.display.XSyncCreateCounter(XSyncValue())
      window.publishSyncCounters()
  
  # set window VM class (can be used by window managers)
  block vmHint:
    var hint: XClassHint
    let name = getAppFilename()
    hint.res_name = name.cstring    # use filename as application name
    hint.res_class = class.cstring  # use class (same as title by default) as window class
    discard window.globals.display.XSetClassHint(window.handle, hint.addr)

  let supportedDndVersion = 4
  discard window.globals.display.XChangeProperty(
    window.handle, window.globals.atoms.xDndAware, XaAtom, 32, PropModeReplace, cast[PCUchar](supportedDndVersion.addr), 1
  )

  window.m_clipboard = ClipboardX11(
    attachedToWindow: window, selectionAtom: window.globals.atoms.clipboard,
    availableKinds: {ClipboardContentKind.text, ClipboardContentKind.other}, availableMimeTypes: @["UTF8_STRING"]
    # todo: detect available kinds/mimetypes
  )
  window.m_selectionClipboard = ClipboardX11(
    attachedToWindow: window, selectionAtom: window.globals.atoms.primary,
    availableKinds: {ClipboardContentKind.text, ClipboardContentKind.other}, availableMimeTypes: @["UTF8_STRING"]
    # todo: detect available kinds/mimetypes
  )
  window.m_dragndropClipboard = ClipboardX11(
    attachedToWindow: window, selectionAtom: window.globals.atoms.xDndSelection,
  )



proc initSoftwareRenderingWindow(
  window: WindowX11SoftwareRendering,
  size: IVec2, screen: ScreenX11,
  fullscreen, frameless, transparent: bool, class: string
) =
  window.basicInitWindow size, screen
  
  if transparent:
    window.m_transparent = true
    let root = window.globals.display.DefaultRootWindow

    var vi: XVisualInfo
    discard window.globals.display.XMatchVisualInfo(window.screen, if transparent: 32 else: 24, TrueColor, vi.addr)

    let cmap = window.globals.display.XCreateColormap(root, vi.visual, AllocNone)
    var swa = XSetWindowAttributes(colormap: cmap)

    window.handle = window.globals.display.XCreateWindow(
      root, 0, 0, size.x.cuint, size.y.cuint, 0, vi.depth, InputOutput, vi.visual,
      CwColormap or CwEventMask or CwBorderPixel or CwBackPixel, swa.addr
    )
  else:
    window.handle = window.globals.display.XCreateSimpleWindow(
      window.globals.display.DefaultRootWindow, 0, 0, size.x.cuint, size.y.cuint,
      0, 0, window.globals.display.BlackPixel(window.screen)
    )

  window.setupWindow fullscreen, frameless, class

  window.gc.gc = window.globals.display.XCreateGC(window.handle, GCForeground or GCBackground, window.gc.gcv.addr)


method `title=`*(window: WindowX11, v: string) =
  discard window.globals.display.XChangeProperty(
    window.handle, window.globals.atoms.netWmName, window.globals.atoms.utf8String, 8,
    PropModeReplace, cast[PCUchar]((if v.len != 0: v[0].addr else: nil)), v.len.cint
  )
  discard window.globals.display.XChangeProperty(
    window.handle, window.globals.atoms.netWmIconName, window.globals.atoms.utf8String, 8,
    PropModeReplace, cast[PCUchar]((if v.len != 0: v[0].addr else: nil)), v.len.cint
  )
  window.globals.display.Xutf8SetWMProperties(window.handle, v, v, nil, 0, nil, nil, nil)

method close*(window: WindowX11) =
  if window.m_closed:
    return
  window.m_closed = true
  discardRenderFrame(window.m_frame)
  let handle = window.handle
  window.handle = 0
  window.globals.windows.del(handle.uint)
  if handle != 0:
    discard window.globals.display.XDestroyWindow(handle)
    discard window.globals.display.XFlush()
  window.pushCloseEvent()

proc backdropBlurSupported(window: WindowX11): bool =
  if window == nil or window.globals == nil or window.globals.display == nil:
    return false
  let supported = window.globals.property(
    window.globals.display.DefaultRootWindow,
    window.globals.atoms.netSupported,
    Atom,
  )
  window.globals.atoms.kdeNetWmBlurBehindRegion in supported.data

method visualCapabilities*(window: WindowX11): set[WindowVisualCapability] =
  if window.backdropBlurSupported():
    result.incl wvcBackdropBlur
    result.incl wvcBackdropBlurRegion

method trySetBackdrop*(window: WindowX11, config: WindowBackdropConfig): bool =
  if config.kind == wbkNone:
    discard window.globals.display.XDeleteProperty(
      window.handle,
      window.globals.atoms.kdeNetWmBlurBehindRegion,
    )
    discard window.globals.display.XFlush()
    window.m_backdrop = WindowBackdropConfig(kind: wbkNone)
    return true

  if not window.transparent or config.kind != wbkBlur or
      wvcBackdropBlur notin window.visualCapabilities:
    return false

  var data = newSeqOfCap[Atom](config.regions.len * 4)
  for region in config.regions:
    if region.size.x <= 0 or region.size.y <= 0:
      return false
    data.add(Atom(cast[uint32](region.pos.x)))
    data.add(Atom(cast[uint32](region.pos.y)))
    data.add(Atom(region.size.x))
    data.add(Atom(region.size.y))

  discard window.globals.display.XChangeProperty(
    window.handle,
    window.globals.atoms.kdeNetWmBlurBehindRegion,
    XaCardinal,
    32,
    PropModeReplace,
    cast[PCUchar](if data.len == 0: nil else: data[0].addr),
    data.len.cint,
  )
  discard window.globals.display.XFlush()
  window.m_backdrop = config
  true


method `fullscreen=`*(window: WindowX11, v: bool) =
  var event = window.globals.newClientMessage(
    window.handle, window.globals.atoms.netWmState, [Atom 2, window.globals.atoms.netWmStateFullscreen]
  )
  discard window.globals.display.XSendEvent(
    window.handle, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
  )

  discard XFlush window.globals.display


method `frameless=`*(window: WindowX11, v: bool) =
  if window.m_frameless == v: return
  window.m_frameless = v
  
  case window.globals.wmForFramelessKind
  of WmForFramelessKind.motiv:
    type MWMHints = object
      flags: culong
      functions: culong
      decorations: culong
      input_mode: culong
      status: culong
    
    var hints = MWMHints(flags: culong (if v: 1 else: 0) shl 1)
    discard window.globals.display.XChangeProperty(
      window.handle, window.globals.atoms.frameless, window.globals.atoms.frameless, 32, PropModeReplace,
      cast[cstring](hints.addr), MWMHints.sizeof div 4
    )

  of WmForFramelessKind.kwm, WmForFramelessKind.other:
    var hints: clong = if v: 0 else: 1
    discard window.globals.display.XChangeProperty(
      window.handle, window.globals.atoms.frameless, window.globals.atoms.frameless, 32, PropModeReplace,
      cast[cstring](hints.addr), clong.sizeof div 4
    )

  else: discard window.globals.display.XSetTransientForHint(window.handle, window.globals.display.RootWindow(window.screen))
  
  if window.visible and not v:
    # "reopen" window to apply the changes
    discard window.globals.display.XUnmapWindow(window.handle)
    discard window.globals.display.XMapWindow(window.handle)

  window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
    window: window, kind: StateBoolChangedEventKind.frameless, value: v
  )


method `size=`*(window: WindowX11, v: IVec2) =
  if window.fullscreen:
    window.fullscreen = false
  
  window.m_size = v
  if window of WindowX11SoftwareRendering:
    window.WindowX11SoftwareRendering.resizePixelBuffer(window.m_size)
  discard window.globals.display.XResizeWindow(window.handle, v.x.cuint, v.y.cuint)

method `pos=`*(window: WindowX11, v: IVec2) =
  if window.m_fullscreen: return
  window.m_pos = v
  discard window.globals.display.XMoveWindow(window.handle, v.x.cint, v.y.cint)

method reposition*(window: WindowX11, v: PopupPlacement) =
  procCall anyWindow.Window(window).reposition(v)
  if not window.isPopup:
    return

  let parent = window.parentWindow().WindowX11
  if parent == nil:
    return

  let parentPos = parent.globals.absolutePos(parent.handle)
  let bounds = parent.globals.popupConstraintBounds(parentPos + v.anchorRectPos)
  let rect = resolvePopupRect(
    parentPos,
    bounds.pos,
    bounds.size,
    v,
  )
  if window.m_size != rect.size:
    window.size = rect.size
  window.pos = rect.pos


proc setX11Cursor(window: WindowX11, v: anyWindow.Cursor) =
  if window.xCursor != 0:
    discard window.globals.display.XFreeCursor(window.xCursor)
    window.xCursor = 0
  
  case v.kind
  of builtin:
    case v.builtin
    of BuiltinCursor.arrow:           window.xcursor = window.globals.display.XCreateFontCursor(XC_left_ptr)
    of BuiltinCursor.arrowUp:         window.xcursor = window.globals.display.XCreateFontCursor(XC_center_ptr)
    of BuiltinCursor.arrowRight:      window.xcursor = window.globals.display.XCreateFontCursor(XC_right_ptr)
    of BuiltinCursor.wait:            window.xcursor = window.globals.display.XCreateFontCursor(XC_watch)
    of BuiltinCursor.arrowWait:       window.xcursor = window.globals.display.XCreateFontCursor(XC_watch) #! no needed cursor
    of BuiltinCursor.pointingHand:    window.xcursor = window.globals.display.XCreateFontCursor(XC_hand1)
    of BuiltinCursor.grab:            window.xcursor = window.globals.display.XCreateFontCursor(XC_hand2)
    of BuiltinCursor.text:            window.xcursor = window.globals.display.XCreateFontCursor(XC_xterm)
    of BuiltinCursor.cross:           window.xcursor = window.globals.display.XCreateFontCursor(XC_tcross)
    of BuiltinCursor.sizeAll:         window.xcursor = window.globals.display.XCreateFontCursor(XC_fleur)
    of BuiltinCursor.sizeVertical:    window.xcursor = window.globals.display.XCreateFontCursor(XC_sb_v_double_arrow)
    of BuiltinCursor.sizeHorizontal:  window.xcursor = window.globals.display.XCreateFontCursor(XC_sb_h_double_arrow)
    of BuiltinCursor.sizeTopLeft:     window.xcursor = window.globals.display.XCreateFontCursor(XC_ul_angle)
    of BuiltinCursor.sizeTopRight:    window.xcursor = window.globals.display.XCreateFontCursor(XC_ur_angle)
    of BuiltinCursor.sizeBottomLeft:  window.xcursor = window.globals.display.XCreateFontCursor(XC_ll_angle)
    of BuiltinCursor.sizeBottomRight: window.xcursor = window.globals.display.XCreateFontCursor(XC_lr_angle)
    of BuiltinCursor.hided:
      var data: array[1, char]
      let blank = window.globals.display.XCreateBitmapFromData(
        window.globals.display.DefaultRootWindow, cast[cstring](data[0].addr), 1, 1
      )
      var pass: XColor
      window.xcursor = x.Cursor window.globals.display.XCreatePixmapCursor(blank, blank, pass.addr, pass.addr, 0, 0)
      discard window.globals.display.XFreePixmap blank

  of image:
    if v.image.pixels.size.x * v.image.pixels.size.y == 0:
      window.cursor = anyWindow.Cursor(kind: builtin, builtin: hided)
      return

    let sourceFormat = v.image.pixels.format  # to convert pixels back later
    var buffer = v.image.pixels
    convertPixelsInplace(buffer.data, buffer.size, sourceFormat, PixelBufferFormat.xrgb_32bit)
    
    var ci = CursorImage(
      ver: 1,
      normalSize: (if buffer.size.x > buffer.size.y: buffer.size.x.uint32 else: buffer.size.y.uint32),
      size: buffer.size,
      origin: v.image.origin,
      pixels: buffer.data
    )
    if XcursorImageLoadCursor == nil:
      convertPixelsInplace(
        buffer.data, buffer.size, PixelBufferFormat.xrgb_32bit, sourceFormat
      )
      return
    window.xCursor = window.globals.display.XcursorImageLoadCursor(ci.addr)
    
    convertPixelsInplace(buffer.data, buffer.size, PixelBufferFormat.xrgb_32bit, sourceFormat)

  discard window.globals.display.XDefineCursor(window.handle, window.xCursor)
  discard window.globals.display.XSync(0)


proc setTemporaryCursor(window: WindowX11, v: BuiltinCursor) =
  if window.temporaryCursor.isSome and window.temporaryCursor.get == v: return
  window.temporaryCursor = some v
  window.setX11Cursor(anyWindow.Cursor(kind: builtin, builtin: v))

proc clearTemporaryCursor(window: WindowX11) =
  if window.temporaryCursor.isNone: return
  window.temporaryCursor = options.none BuiltinCursor
  window.setX11Cursor(window.m_cursor)


method `cursor=`*(window: WindowX11, v: anyWindow.Cursor) =
  if v.kind == builtin and window.cursor.kind == builtin and v.builtin == window.cursor.builtin: return
  if window.temporaryCursor.isNone:
    window.setX11Cursor(v)
  window.m_cursor = v


proc newPixmap(buffer: PixelBuffer, window: WindowX11): Pixmap =
  result = window.globals.display.XCreatePixmap(
    window.handle, buffer.size.x.cuint, buffer.size.y.cuint, cuint window.globals.display.DefaultDepth(window.screen)
  )
  var image = window.globals.asXImage(buffer.data, ivec2(buffer.size.x, buffer.size.y))
  var gc: GraphicsContext
  gc.gc = window.globals.display.XCreateGC(result, GCForeground or GCBackground, gc.gcv.addr)
  discard window.globals.display.XPutImage(result, gc.gc, image.addr, 0, 0, 0, 0, buffer.size.x.cuint, buffer.size.y.cuint)


method `icon=`*(window: WindowX11, v: nil.typeof) =
  if window.xicon != 0: discard window.globals.display.XFreePixmap(window.xicon)
  if window.xiconMask != 0: discard window.globals.display.XFreePixmap(window.xiconMask)
  window.xicon = 0.Pixmap
  window.xiconMask = 0.Pixmap
  var hints = XWmHints(flags: IconPixmapHint or IconMaskHint, iconPixmap: window.xicon, iconMask: window.xiconMask)
  discard window.globals.display.XSetWMHints(window.handle, hints.addr)


method `icon=`*(window: WindowX11, v: PixelBuffer) =
  if v.size.x * v.size.y == 0: window.icon = nil
  if window.xicon != 0: discard window.globals.display.XFreePixmap(window.xicon)
  if window.xiconMask != 0: discard window.globals.display.XFreePixmap(window.xiconMask)
  let pixelCount = v.size.x * v.size.y

  window.xicon = newPixmap(v, window)

  # convert alpha channel to bit mask (semi-transparency is not supported)
  var mask = newSeq[uint32](pixelCount)
  case v.format
  of PixelBufferFormat.bgrx_32bit, PixelBufferFormat.rgba_32bit, PixelBufferFormat.rgbx_32bit, PixelBufferFormat.bgra_32bit:
    proc alphaAt(buffer: PixelBuffer, i: int): byte =
      cast[ptr UncheckedArray[array[4, byte]]](buffer.data)[i][3]

    for i in 0..<pixelCount:
      mask[i] = (if v.alphaAt(i) > 127: 0xff000000'u32 else: 0xffffffff'u32)
  
  of PixelBufferFormat.xrgb_32bit:
    proc alphaAt(buffer: PixelBuffer, i: int): byte =
      cast[ptr UncheckedArray[array[4, byte]]](buffer.data)[i][0]

    for i in 0..<pixelCount:
      mask[i] = (if v.alphaAt(i) > 127: 0xff000000'u32 else: 0xffffffff'u32)

  of PixelBufferFormat.bgru_32bit, PixelBufferFormat.urgb_32bit, PixelBufferFormat.rgbu_32bit:
    for i in 0..<pixelCount:
      mask[i] = 0xffffffff'u32
  
  window.xiconMask = newPixmap(PixelBuffer(data: mask[0].addr, size: v.size), window)

  var hints = XWmHints(flags: IconPixmapHint or IconMaskHint, iconPixmap: window.xicon, iconMask: window.xiconMask)
  discard window.globals.display.XSetWMHints(window.handle, hints.addr)


method pixelBuffer*(window: WindowX11SoftwareRendering): PixelBuffer =
  result = PixelBuffer(
    data: window.pixels,
    size: window.m_size,
    format: (if window.transparent: PixelBufferFormat.bgrx_32bit else: PixelBufferFormat.bgru_32bit),
  )


method uiScale*(window: WindowX11): float32 =
  const defaultScreenDpi = 96.0'f32
  if window.isNil or window.globals.isNil or window.globals.display.isNil:
    return 1'f32

  let xftDpi = window.globals.display.XGetDefault("Xft", "dpi")
  if xftDpi.isNil:
    return 1'f32

  try:
    let dpi = parseFloat($xftDpi).float32
    if dpi > 0'f32:
      return dpi / defaultScreenDpi
  except ValueError:
    discard
  1'f32


method endSwapBuffers(window: WindowX11SoftwareRendering) =
  if not window.softwarePresentEnabled:
    return
  if window.pixels == nil: return
  var ximg = window.globals.asXImage(window.pixels, window.m_size, window.transparent)
  
  discard window.globals.display.XPutImage(
    window.handle, window.gc.gc, ximg.addr, 0, 0, 0, 0, window.m_size.x.cuint, window.m_size.y.cuint
  )


method `maximized=`*(window: WindowX11, v: bool) =
  if window.m_maximized == v: return
  if window.fullscreen:
    window.fullscreen = false
  var event = window.globals.newClientMessage(
    window.handle, window.globals.atoms.netWmState, [Atom v, window.globals.atoms.netWmStateMaximizedHorz]
  )
  discard window.globals.display.XSendEvent(
    window.globals.display.DefaultRootWindow, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
  )
  event.xclient.data.l[1] = window.globals.atoms.netWmStateMaximizedVert.int
  discard window.globals.display.XSendEvent(
    window.globals.display.DefaultRootWindow, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
  )
  window.m_maximized = v
  window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
    window: window, kind: StateBoolChangedEventKind.maximized, value: v
  )


proc releaseAllKeys(window: WindowX11) =
  ## release all pressed keys
  ## needed when window loses focus
  for k in window.keyboard.pressed.items:
    window.keyboard.pressed.excl k
    window.refreshKeyboardModifiers()
    window.eventsHandler.onKey.pushEvent KeyEvent(
      window: window, key: k, pressed: false, repeated: false, generated: true, modifiers: window.keyboard.modifiers
    )

  for b in window.mouse.pressed:
    window.mouse.pressed.excl b
    window.eventsHandler.onMouseButton.pushEvent MouseButtonEvent(window: window, button: b, pressed: false, generated: true)


method `minimized=`*(window: WindowX11, v: bool) =
  window.m_minimized = v
  if not v:
    discard window.globals.display.XRaiseWindow(window.handle)
  else:
    window.releaseAllKeys()
    discard window.globals.display.XIconifyWindow(window.handle, window.globals.display.DefaultScreen)


method `visible=`*(window: WindowX11, v: bool) =
  if v == window.m_visible: return
  window.m_visible = v
  if v:
    discard window.globals.display.XMapRaised(window.handle)
  else:
    discard window.globals.display.XUnmapWindow(window.handle)


proc applyMinSizeHint*(hints: var XSizeHints, size: IVec2) =
  if size.x <= 0 or size.y <= 0:
    hints.flags = hints.flags and not PMinSize
  else:
    hints.flags = hints.flags or PMinSize
    hints.minWidth = size.x
    hints.minHeight = size.y


proc applyMaxSizeHint*(hints: var XSizeHints, size: IVec2) =
  if size.x <= 0 or size.y <= 0:
    hints.flags = hints.flags and not PMaxSize
  else:
    hints.flags = hints.flags or PMaxSize
    hints.maxWidth = size.x
    hints.maxHeight = size.y


method `resizable=`*(window: WindowX11, v: bool) =
  window.m_resizable = v
  let size = window.size

  var hints: XSizeHints
  discard window.globals.display.XGetNormalHints(window.handle, hints.addr)
  if v: hints.flags = hints.flags and not (PMinSize or PMaxSize)
  else: hints.flags = hints.flags or PMinSize or PMaxSize
  hints.minWidth = size.x
  hints.minHeight = size.y
  hints.maxWidth = size.x
  hints.maxHeight = size.y
  discard window.globals.display.XSetNormalHints(window.handle, hints.addr)


method `minSize=`*(window: WindowX11, v: IVec2) =
  window.m_minSize = v
  var hints: XSizeHints
  discard window.globals.display.XGetNormalHints(window.handle, hints.addr)
  hints.applyMinSizeHint(v)
  discard window.globals.display.XSetNormalHints(window.handle, hints.addr)


method `maxSize=`*(window: WindowX11, v: IVec2) =
  window.m_maxSize = v
  var hints: XSizeHints
  discard window.globals.display.XGetNormalHints(window.handle, hints.addr)
  hints.applyMaxSizeHint(v)
  discard window.globals.display.XSetNormalHints(window.handle, hints.addr)


method startInteractiveMove*(window: WindowX11, pos: Option[Vec2]) =
  # todo?: remove `pos` argument and use last click event cursor pos

  window.releaseAllKeys()
  let pos = pos.get((window.globals.cursor().pos - window.m_pos).vec2) + window.m_pos.vec2
  discard window.globals.display.XUngrabPointer(0)
  discard XFlush window.globals.display

  var event = window.globals.newClientMessage(
    window.handle,
    window.globals.atoms.netWmMoveResize,
    [pos.x.int64, pos.y.int64, 8, 1, 0]  # int64 means clong, 8 means _NET_WM_MOVERESIZE_MOVE, 1 means left mouse button
  )
  discard window.globals.display.XSendEvent(
    window.globals.display.DefaultRootWindow, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
  )
  window.isBeengInteractivelyResizedOrMoved = true

method startInteractiveResize*(window: WindowX11, edge: Edge, pos: Option[Vec2]) =
  window.releaseAllKeys()
  let pos = pos.get((window.globals.cursor().pos - window.m_pos).vec2) + window.m_pos.vec2
  discard window.globals.display.XUngrabPointer(0)
  discard XFlush window.globals.display

  var event = window.globals.newClientMessage(
    window.handle,
    window.globals.atoms.netWmMoveResize,
    [
      pos.x.int64, pos.y.int64,  # int64 means clong
      case edge
      of Edge.topLeft: 0
      of Edge.top: 1
      of Edge.topRight: 2
      of Edge.right: 3
      of Edge.bottomRight: 4
      of Edge.bottom: 5
      of Edge.bottomLeft: 6
      of Edge.left: 7,
      1, 0  # 1 means left mouse button
    ]
  )
  discard window.globals.display.XSendEvent(
    window.globals.display.DefaultRootWindow, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
  )
  window.isBeengInteractivelyResizedOrMoved = true


proc onInteractiveResizeOrMoveFinished(window: WindowX11) =
  window.isBeengInteractivelyResizedOrMoved = false

  # todo: "press" all keys and mouse buttons currently beeng pressed


method showWindowMenu*(window: WindowX11, pos: Option[Vec2]) =
  discard


method setInputRegion*(window: WindowX11, pos, size: Vec2) =
  procCall anyWindow.Window(window).setInputRegion(pos, size)
  # todo: use XShape to cut window input region


method content*(clipboard: ClipboardX11, kind: ClipboardContentKind, mimeType: string): ClipboardContent =
  proc emptyContent(kind: ClipboardContentKind, mimeType: string): ClipboardContent =
    if kind == ClipboardContentKind.other:
      result = ClipboardContent(kind: other, mimeType: mimeType)
    else:
      result = ClipboardContent(kind: kind)

  let globals = clipboard.attachedToWindow.globals
  if globals.display.XGetSelectionOwner(clipboard.selectionAtom) == None:
    return emptyContent(kind, mimeType)

  proc requestSelection(mime: string): tuple[ok: bool, data: string] =
    clipboard.m_data = options.none string
    clipboard.m_dataIsValid = false

    discard globals.display.XConvertSelection(
      clipboard.selectionAtom, globals.display.XInternAtom(cstring mime, 0),
      globals.atoms.siwin_clipboardTargetProperty, clipboard.attachedToWindow.handle, CurrentTime
    )

    while clipboard.m_data.isNone:
      clipboard.attachedToWindow.step()

    result.ok = clipboard.m_dataIsValid
    if clipboard.m_data.isSome:
      result.data = clipboard.m_data.get

  var data = ""
  var requestSucceeded = false
  var requestedMimeType = mimeType

  case kind
  of ClipboardContentKind.text:
    var mimeCandidates: seq[string]

    proc addMimeCandidate(mime: string) =
      if mime.len > 0 and mime notin mimeCandidates:
        mimeCandidates.add mime

    addMimeCandidate "text/plain;charset=utf-8"
    addMimeCandidate "UTF8_STRING"
    addMimeCandidate "STRING"
    addMimeCandidate "TEXT"
    addMimeCandidate "text/plain"
    addMimeCandidate mimeType

    for candidate in mimeCandidates:
      let res = requestSelection(candidate)
      if res.ok:
        requestSucceeded = true
        requestedMimeType = candidate
        data = res.data
        break

  of ClipboardContentKind.files:
    requestedMimeType = "text/uri-list"
    let res = requestSelection(requestedMimeType)
    requestSucceeded = res.ok
    data = res.data

  of ClipboardContentKind.other:
    let res = requestSelection(requestedMimeType)
    requestSucceeded = res.ok
    data = res.data

  if not requestSucceeded:
    clipboard.m_data = options.none string
    return emptyContent(kind, requestedMimeType)

  case kind
  of ClipboardContentKind.text:
    result = ClipboardContent(kind: kind, text: data)
  
  of ClipboardContentKind.files:
    let uris = data.splitLines
    var files: seq[string]
    for uri in uris:
      let uri = parseUri(uri)
      if uri.scheme == "file":
        files.add uri.path.decodeUrl

    result = ClipboardContent(kind: kind, files: files)
  
  of ClipboardContentKind.other:
    result = ClipboardContent(kind: kind, mimeType: requestedMimeType, data: data)
  
  clipboard.m_data = options.none string


method `content=`*(clipboard: ClipboardX11, content: ClipboardConvertableContent) =
  clipboard.m_userContent = content
  discard clipboard.attachedToWindow.globals.display.XSetSelectionOwner(
    clipboard.selectionAtom, clipboard.attachedToWindow.handle, CurrentTime
  )


method `dragStatus=`*(window: WindowX11, v: DragStatus) =
  if window.dragSourceWindow == 0: return

  var event = window.globals.newClientMessage(
    window.dragSourceWindow, window.globals.atoms.xDndStatus, [window.handle.clong]
  )
  event.xclient.data.l[1] = (if v != DragStatus.rejected: 1 else: 0).clong

  case v
  of DragStatus.accepted:
    event.xclient.data.l[4] = window.globals.atoms.xDndActionPrivate.clong
  of DragStatus.rejected:
    discard

  discard window.globals.display.XSendEvent(
    window.dragSourceWindow, 0, NoEventMask, event.addr
  )
  window.lastDragStatus = v
  window.dragStatusSent = true


proc emulateWindowTitleAndBorderBehaviour(window: WindowX11, prevMousePos: Vec2) =
  case window.windowPartAt(prevMousePos)
  of WindowPart.border_top_left:      window.setTemporaryCursor(BuiltinCursor.sizeTopLeft)
  of WindowPart.border_top_right:     window.setTemporaryCursor(BuiltinCursor.sizeTopRight)
  of WindowPart.border_bottom_left:   window.setTemporaryCursor(BuiltinCursor.sizeBottomLeft)
  of WindowPart.border_bottom_right:  window.setTemporaryCursor(BuiltinCursor.sizeBottomRight)
  of WindowPart.border_top:           window.setTemporaryCursor(BuiltinCursor.sizeVertical)
  of WindowPart.border_bottom:        window.setTemporaryCursor(BuiltinCursor.sizeVertical)
  of WindowPart.border_left:          window.setTemporaryCursor(BuiltinCursor.sizeHorizontal)
  of WindowPart.border_right:         window.setTemporaryCursor(BuiltinCursor.sizeHorizontal)
  else: window.clearTemporaryCursor()

  if window.mouse.pressed == {MouseButton.left} and window.clicking == {MouseButton.left}:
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


proc clearDragState(window: WindowX11) =
  window.dragSourceWindow = 0
  window.dragPositionTimestamp = CurrentTime  # the 0
  window.lastDragStatus = DragStatus.rejected
  window.dragStatusSent = false


method firstStep*(window: WindowX11, makeVisible = true) =
  if makeVisible:
    window.visible = true

  window.m_pos = window.globals.absolutePos(window.handle)
  window.mouse.pos = (window.globals.cursor().pos - window.m_pos).vec2
  
  if window of WindowX11SoftwareRendering:
    window.WindowX11SoftwareRendering.resizePixelBuffer(window.m_size)
  window.eventsHandler.onResize.pushEvent ResizeEvent(window: window, size: window.m_size, initial: true)
  window.lastTickTime = getMonoTime()


proc dispatchWindowEvent(
  window: WindowX11,
  ev, nextEvent: XEvent,
  hasNextEvent: bool,
) =
  proc extractKey(xkey: XKeyEvent): Key =
    var i = 0
    while i < 4 and result == Key.unknown:
      result = xkeyToKey(XLookupKeysym(xkey.unsafeaddr, i.cint))
      inc i

  proc pressAllKeys(window: WindowX11) =
    ## press pressed in system keys and mouse buttons
    ## needed when window gets focus
    proc queryKeyboardState: set[0..255] =
      var r: array[32, char]
      discard window.globals.display.XQueryKeymap(r)
      result = cast[ptr set[0..255]](r.addr)[]

    let keys = queryKeyboardState().mapit(xkeyToKey window.globals.display.XKeycodeToKeysym(it.char, 0))
    for k in keys: # press pressed in system keys
      if k == Key.unknown: continue
      window.keyboard.pressed.incl k
      window.refreshKeyboardModifiers()
      window.eventsHandler.onKey.pushEvent KeyEvent(
        window: window, key: k, pressed: false, repeated: false, modifiers: window.keyboard.modifiers
      )
    
    # todo: press pressed in system mouse buttons


  proc handleEvent(ev: XEvent, nextEv: XEvent, hasNextEvent: bool) =
    template button: MouseButton =
      case ev.xbutton.button
      of 1: MouseButton.left
      of 2: MouseButton.middle
      of 3: MouseButton.right
      of 8: MouseButton.backward
      of 9: MouseButton.forward
      else: MouseButton.left

    template isScroll: bool = ev.xbutton.button.int in 4..7

    template scrollDeltaY: float =
      case ev.xbutton.button
      of 4: -1  # scroll up
      of 5: 1   # scroll down
      else: 0

    template scrollDeltaX: float =
      case ev.xbutton.button
      of 6: -1  # scroll left
      of 7: 1   # scroll right
      else: 0

    let repeated = window.prevEventIsKeyUpRepeated
    window.prevEventIsKeyUpRepeated = false

    case ev.theType
    of Expose:
      window.redraw()
    
    of ClientMessage:
      if ev.xclient.message_type == window.globals.atoms.xDndEnter:
        window.dragSourceWindow = x.Window ev.xclient.data.l[0]

        var availableMimeTypes: seq[string]
        if (ev.xclient.data.l[1] and 1) == 1:
          let typeList = window.globals.property(window.dragSourceWindow, window.globals.atoms.xDndTypeList, Atom)
          for atom in typeList.data:
            availableMimeTypes.add $window.globals.display.XGetAtomName(atom)
        else:
          if ev.xclient.data.l[2] != 0: availableMimeTypes.add $window.globals.display.XGetAtomName(ev.xclient.data.l[2].Atom)
          if ev.xclient.data.l[3] != 0: availableMimeTypes.add $window.globals.display.XGetAtomName(ev.xclient.data.l[3].Atom)
          if ev.xclient.data.l[4] != 0: availableMimeTypes.add $window.globals.display.XGetAtomName(ev.xclient.data.l[4].Atom)
        
        availableMimeTypes = availableMimeTypes.deduplicate

        window.m_dragndropClipboard.availableKinds = {ClipboardContentKind.other}
        window.m_dragndropClipboard.availableMimeTypes = availableMimeTypes
        
        if "text/plain" in availableMimeTypes:
          window.m_dragndropClipboard.availableKinds.incl ClipboardContentKind.text
        
        if "text/uri-list" in availableMimeTypes:
          window.m_dragndropClipboard.availableKinds.incl ClipboardContentKind.files

        window.m_dragndropClipboard.onContentChanged.pushEvent ClipboardContentChangedEvent(
          clipboard: window.m_dragndropClipboard,
          availableKinds: window.m_dragndropClipboard.availableKinds,
          availableMimeTypes: window.m_dragndropClipboard.availableMimeTypes,
        )
      
      elif ev.xclient.message_type == window.globals.atoms.xDndPosition:
        # todo: xDndPosition sends not only position
        window.mouse.pos = (
          ivec2(((ev.xclient.data.l[2] shr 16) and 0xFFFF).int32, (ev.xclient.data.l[2] and 0xFFFF).int32) - window.pos
        ).vec2
        window.dragPositionTimestamp = x.Time ev.xclient.data.l[3]

        window.dragStatusSent = false
        window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.moveWhileDragging)
        
        if not window.dragStatusSent:  # make sure source window don't forget about us
          window.dragStatus = window.lastDragStatus

      
      elif ev.xclient.message_type == window.globals.atoms.xDndLeave:
        window.clearDragState()
        window.m_dragndropClipboard.availableKinds = {}
        window.m_dragndropClipboard.availableMimeTypes = @[]
        window.m_dragndropClipboard.onContentChanged.pushEvent ClipboardContentChangedEvent(
          clipboard: window.m_dragndropClipboard
        )
      
      elif ev.xclient.message_type == window.globals.atoms.xDndDrop:
        window.eventsHandler.onDrop.pushEvent DropEvent(window: window)
        window.clearDragState()
        window.m_dragndropClipboard.availableKinds = {}
        window.m_dragndropClipboard.availableMimeTypes = @[]
        window.m_dragndropClipboard.onContentChanged.pushEvent ClipboardContentChangedEvent(
          clipboard: window.m_dragndropClipboard
        )
      
      elif ev.xclient.data.l[0] == window.globals.atoms.wmDeleteWindow.clong:
        if window.closeRequestAccepted():
          close window

      elif ev.xclient.data.l[0] == window.globals.atoms.netWmSyncRequest.clong:
        window.lastSync = XSyncValue(
          lo: cast[uint32](ev.xclient.data.l[2]),
          hi: cast[int32](ev.xclient.data.l[3])
        )
        window.extendedSyncRequest =
          ev.xclient.data.l[4] != 0 and window.xExtendedSyncCounter.int != 0
        window.syncState = SyncState.syncRecieved
        window.redrawRequested = false  # hold on, wait for ConfigureNotify

    of ConfigureNotify:
      let state = (let (kind, data) = window.globals.property(
        window.handle, window.globals.atoms.netWmState, Atom); if kind == XaAtom: data else: @[]
      )
      if window.globals.atoms.netWmStateFullscreen in state != window.m_fullscreen:
        window.m_fullscreen = not window.m_fullscreen
        window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
          window: window, kind: StateBoolChangedEventKind.fullscreen, value: window.m_fullscreen
        )
      
      if (
        window.globals.atoms.netWmStateMaximizedHorz in state and
        window.globals.atoms.netWmStateMaximizedVert in state
      ) != window.m_maximized:
        window.m_maximized = not window.m_maximized
        window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
          window: window, kind: StateBoolChangedEventKind.maximized, value: window.m_maximized
        )

      if ev.xconfigure.width != window.m_size.x or ev.xconfigure.height != window.m_size.y:
        window.m_size = ivec2(ev.xconfigure.width.int32, ev.xconfigure.height.int32)
        if window of WindowX11SoftwareRendering:
          window.WindowX11SoftwareRendering.resizePixelBuffer(window.m_size)
        window.eventsHandler.onResize.pushEvent ResizeEvent(window: window, size: window.m_size, initial: false)

      let absolutePos = window.globals.absolutePos(window.handle)
      if absolutePos != window.m_pos:
        window.m_pos = absolutePos
        window.mouse.pos = (window.globals.cursor().pos - window.m_pos).vec2
        window.eventsHandler.onWindowMove.pushEvent WindowMoveEvent(window: window, pos: window.m_pos)
      
      if window.syncState == SyncState.syncRecieved:
        window.syncState = SyncState.syncAndConfigureRecieved

      window.redrawRequested = true

    of MotionNotify:
      emulateWindowTitleAndBorderBehaviour(window, window.mouse.pos)
      window.mouse.pos = vec2(ev.xmotion.x.float32, ev.xmotion.y.float32)
      window.clicking = {}
      window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.move)

    of ButtonPress:
      if not isScroll:
        let nows = getMonoTime()
        window.mouse.pressed.incl button
        window.clicking.incl button

        if (nows - window.lastClickTime).inMilliseconds < 200:
          window.eventsHandler.onClick.pushEvent ClickEvent(
            window: window, button: button, pos: window.mouse.pos, double: true
          )
          window.doubleClickHandled = true
        else:
          window.doubleClickHandled = false
        
        window.eventsHandler.onMouseButton.pushEvent MouseButtonEvent(window: window, button: button, pressed: true)
      elif scrollDeltaX != 0 or scrollDeltaY != 0:
        window.eventsHandler.onScroll.pushEvent ScrollEvent(window: window, delta: scrollDeltaY, deltaX: scrollDeltaX)

    of ButtonRelease:
      if window.isBeengInteractivelyResizedOrMoved and button == MouseButton.left:
        let pos = window.globals.cursor().pos - window.m_pos
        var event = window.globals.newClientMessage(
          window.handle,
          window.globals.atoms.netWmMoveResize,
          [pos.x.int64, pos.y.int64, 11, 1, 0]  # int64 means clong, 11 means _NET_WM_MOVERESIZE_CANCEL, 1 means left mouse button
        )
        discard window.globals.display.XSendEvent(
          window.globals.display.DefaultRootWindow, 0, SubstructureNotifyMask or SubstructureRedirectMask, event.addr
        )
        window.onInteractiveResizeOrMoveFinished()

      if not isScroll:
        let nows = getMonoTime()
        window.mouse.pressed.excl button

        if button in window.clicking:
          if not window.doubleClickHandled:
            window.eventsHandler.onClick.pushEvent ClickEvent(
              window: window, button: button, pos: window.mouse.pos, double: false
            )
            window.lastClickTime = nows
          window.clicking.excl button

        window.eventsHandler.onMouseButton.pushEvent MouseButtonEvent(window: window, button: button, pressed: false)

    of LeaveNotify:
      emulateWindowTitleAndBorderBehaviour(window, window.mouse.pos)
      window.clicking = {}
      window.mouse.pos = vec2(ev.xcrossing.x.float32, ev.xcrossing.y.float32)
      window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.leave)
    
    of EnterNotify:
      if window.isBeengInteractivelyResizedOrMoved:
        # for some reason, window.handle.geometry.pos returns (0, 0), but we can deduce window position using
        # difference between global mouse position and window-based mouse position we got from EnterNotify
        window.m_pos = window.globals.cursor().pos - ivec2(ev.xcrossing.x, ev.xcrossing.y)

        window.onInteractiveResizeOrMoveFinished()

      emulateWindowTitleAndBorderBehaviour(window, window.mouse.pos)
      window.clicking = {}
      window.mouse.pos = vec2(ev.xcrossing.x.float32, ev.xcrossing.y.float32)
      window.eventsHandler.onMouseMove.pushEvent MouseMoveEvent(window: window, pos: window.mouse.pos, kind: MouseMoveKind.enter)

    of FocusIn:
      window.m_focused = true
      if window.xinContext != nil: XSetICFocus window.xinContext
      window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
        window: window, kind: StateBoolChangedEventKind.focus, value: true
      )
      window.pressAllKeys()
      redraw window

    of FocusOut:
      window.m_focused = false
      if window.xinContext != nil: XUnsetICFocus window.xinContext
      window.eventsHandler.onStateBoolChanged.pushEvent StateBoolChangedEvent(
        window: window, kind: StateBoolChangedEventKind.focus, value: false
      )
      window.releaseAllKeys()

    of KeyPress:
      var key = ev.xkey.extractKey
      if key != Key.unknown:
        window.keyboard.pressed.incl key
        window.refreshKeyboardModifiers()
        window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: key, pressed: true, repeated: repeated, modifiers: window.keyboard.modifiers
        )

      if window.eventsHandler.onTextInput != nil and window.xinContext != nil and (window.keyboard.modifiers * {ModifierKey.control, ModifierKey.alt, ModifierKey.system}).len == 0:
        var status: Status
        var buffer: array[16, char]
        let length = window.xinContext.Xutf8LookupString(ev.xkey.addr, cast[cstring](buffer.addr), buffer.sizeof.cint, nil, status.addr)

        proc toString(str: openArray[char]): string =
          result = newStringOfCap(len(str))
          for ch in str:
            result.add ch

        if length > 0:
          let s = buffer[0..<length].toString()
          if s notin ["\u001B"]:
            window.eventsHandler.onTextInput TextInputEvent(window: window, text: s)

    of KeyRelease:
      var key = ev.xkey.extractKey
      if key != Key.unknown:
        let repeated = hasNextEvent and nextEv.theType == KeyPress and nextEv.xkey.extractKey == key
        if repeated: window.prevEventIsKeyUpRepeated = true

        window.keyboard.pressed.excl key
        window.refreshKeyboardModifiers()
        window.eventsHandler.onKey.pushEvent KeyEvent(
          window: window, key: key, pressed: false, repeated: repeated, modifiers: window.keyboard.modifiers
        )
    
    of SelectionNotify:
      let clipboard =
        if ev.xselection.selection == window.globals.atoms.clipboard:
          window.m_clipboard
        elif ev.xselection.selection == window.globals.atoms.primary:
          window.m_selectionClipboard
        elif ev.xselection.selection == window.globals.atoms.xDndSelection:
          window.m_dragndropClipboard
        else:
          return

      if ev.xselection.property != None:
        clipboard.ClipboardX11.m_dataIsValid = true
        clipboard.ClipboardX11.m_data = options.some window.globals.property(
          window.handle, ev.xselection.property, string
        ).data
        discard window.globals.display.XDeleteProperty(window.handle, ev.xselection.property)
      else:
        clipboard.ClipboardX11.m_dataIsValid = false
        clipboard.ClipboardX11.m_data = some ""
    
    of SelectionRequest:
      template e: untyped = ev.xselectionRequest

      var resp: XSelectionEvent
      resp.theType   = SelectionNotify
      resp.requestor = e.requestor
      resp.selection = e.selection
      resp.property  = e.property
      resp.time      = e.time
      resp.target    = e.target

      proc sendWeCannotHandleRequest(resp: XSelectionEvent, ev: XEvent) =
        discard window.globals.display.XSendEvent(
          e.requestor, 1, NoEventMask, cast[ptr XEvent](resp.addr)
        )

      let clipboard =
        if e.selection == window.globals.atoms.clipboard:
          window.m_clipboard
        elif e.selection == window.globals.atoms.primary:
          window.m_selectionClipboard
        elif e.selection == window.globals.atoms.xDndSelection:
          window.m_dragndropClipboard
        else:
          sendWeCannotHandleRequest(resp, ev)
          return
      
      if e.target == window.globals.atoms.targets:
        # requestor is wanting to know what type of data is available
        var targets = @[window.globals.atoms.targets]

        for cv in clipboard.ClipboardX11.m_userContent.converters:
          case cv.kind
          of ClipboardContentKind.text:
            targets.add [window.globals.atoms.utf8String, XaString, window.globals.display.XInternAtom("TEXT", 0)]
          
          of ClipboardContentKind.files:
            targets.add window.globals.display.XInternAtom("text/uri-list", 0)
          
          of ClipboardContentKind.other:
            targets.add window.globals.display.XInternAtom(cstring cv.mimeType, 0)
        
        discard window.globals.display.XChangeProperty(
          e.requestor, e.property, XaAtom,
          32, PropModeReplace, cast[PCUChar](targets[0].addr), targets.len.cint
        )

        discard window.globals.display.XSendEvent(
          e.requestor, 1, NoEventMask, cast[ptr XEvent](resp.addr)
        )
      
      else:
        # requestor is wanting the data
        let targetType = $window.globals.display.XGetAtomName(e.target)

        var conv: ClipboardContentConverter
        for cv in clipboard.ClipboardX11.m_userContent.converters:
          case cv.kind
          of ClipboardContentKind.text:
            if targetType in ["UTF8_STRING", "STRING", "TEXT"]:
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
          sendWeCannotHandleRequest(resp, ev)
          return

        var content = conv.f(clipboard.ClipboardX11.m_userContent.data, conv.kind, conv.mimeType)

        var data = ""
        case conv.kind
        of ClipboardContentKind.text:
          data = content.text
        
        of ClipboardContentKind.files:
          data = content.files.mapIt($Uri(scheme: "file", path: it.encodeUrl(usePlus=false))).join("\n")
        
        of ClipboardContentKind.other:
          data = content.data
        
        discard window.globals.display.XChangeProperty(
          e.requestor, e.property, resp.target,
          8, PropModeReplace, cast[PCUChar](if data.len != 0: data[0].addr else: nil), data.len.cint
        )

        discard window.globals.display.XSendEvent(
          e.requestor, 1, NoEventMask, cast[ptr XEvent](resp.addr)
        )


    else: discard


  handleEvent(ev, nextEvent, hasNextEvent)
  if window.closed:
    window.pushCloseEvent()


proc dispatchWindowEvent_crossModule(
  window: window.Window,
  ev, nextEvent: XEvent,
  hasNextEvent: bool,
) {.exportc: "siwin_x11_dispatch_window_event".} =
  dispatchWindowEvent(window.WindowX11, ev, nextEvent, hasNextEvent)


method serviceWindow*(window: WindowX11) =
  if window.closed:
    return
  let nows = getMonoTime()
  window.eventsHandler.onTick.pushEvent TickEvent(window: window, deltaTime: nows - window.lastTickTime)
  window.lastTickTime = nows

  if window.opened and (window.redrawRequested or window.hasRenderFrame()) and
      not window.dispatchingRender:
    let
      syncRequested = window.syncState == SyncState.syncAndConfigureRecieved
      extended = syncRequested and window.extendedSyncRequest
      counter = (if extended: window.xExtendedSyncCounter else: window.xSyncCounter)
      requestValue = window.lastSync
    var syncValue = requestValue
    if extended:
      # An odd value holds compositor updates until the following even value.
      syncValue.lo = syncValue.lo or 1
      if window.redrawRequested:
        discard window.globals.display.XSyncSetCounter(counter, syncValue)
        discard XFlush window.globals.display
      syncValue.lo = syncValue.lo + 1
      if syncValue.lo == 0:
        syncValue.hi = syncValue.hi +% 1
    try:
      let resize = window.m_rendersResizeSynchronously and syncRequested and counter.int != 0
      if window.serviceRender(resize):
        window.beginSwapBuffers()
        window.endSwapBuffers()
    finally:
      if window.opened and syncRequested and not window.hasRenderFrame():
        if XSyncSetCounter != nil and counter.int != 0:
          discard window.globals.display.XSyncSetCounter(counter, syncValue)
        if window.syncState == SyncState.syncAndConfigureRecieved and
            window.lastSync == requestValue:
          window.syncState = SyncState.none
      discard XFlush window.globals.display


method frameWaker*(window: WindowX11): EventLoopWaker =
  eventLoopWaker(window.globals)

method step*(window: WindowX11) =
  discard window.globals.waitEvents(initDuration(milliseconds = 1))
  window.serviceWindow()


proc newSoftwareRenderingWindowX11*(
  globals: SiwinGlobalsX11,
  size = ivec2(1280, 720),
  title = "",
  screen = globals.defaultScreenX11(),
  resizable = true,
  fullscreen = false,
  frameless = false,
  transparent = false,

  class = "", # window class (used in x11), equals to title if not specified
): WindowX11SoftwareRendering =
  new result
  result.softwarePresentEnabled = true
  result.globals = globals
  result.initSoftwareRenderingWindow(
    size, screen, fullscreen, frameless, transparent, (if class == "": title else: class)
  )
  result.title = title
  if not resizable: result.resizable = false

proc newPopupWindowX11*(
  globals: SiwinGlobalsX11,
  parent: WindowX11,
  placement: PopupPlacement,
  transparent = false,
  grab = true,
): WindowX11SoftwareRendering =
  if parent == nil:
    raise ValueError.newException("Popup windows require a parent window")
  new result
  result.softwarePresentEnabled = true
  result.globals = globals
  let screen = globals.defaultScreenX11()
  result.basicInitWindow(placement.popupSize(), screen)

  if transparent:
    result.m_transparent = true
    let root = globals.display.DefaultRootWindow

    var vi: XVisualInfo
    if globals.display.XMatchVisualInfo(screen.id, 32, TrueColor, vi.addr) == 0:
      raise OSError.newException("X11 does not provide a 32-bit TrueColor visual for transparent popup windows")

    let cmap = globals.display.XCreateColormap(root, vi.visual, AllocNone)
    var swa = XSetWindowAttributes(
      colormap: cmap,
      override_redirect: 1,
      save_under: 1,
      border_pixel: 0,
    )

    result.handle = globals.display.XCreateWindow(
      root, 0, 0, placement.popupSize().x.cuint, placement.popupSize().y.cuint, 0,
      vi.depth, InputOutput, vi.visual,
      CwColormap or CWOverrideRedirect or CWSaveUnder or CWBorderPixel,
      swa.addr
    )
  else:
    var swa = XSetWindowAttributes(
      override_redirect: 1,
      save_under: 1,
      background_pixel: globals.display.BlackPixel(screen.id),
      border_pixel: 0,
    )
    result.handle = globals.display.XCreateWindow(
      globals.display.DefaultRootWindow, 0, 0, placement.popupSize().x.cuint, placement.popupSize().y.cuint, 0,
      CopyFromParent, InputOutput, nil,
      CWOverrideRedirect or CWSaveUnder or CWBackPixel or CWBorderPixel,
      swa.addr
    )

  result.setupWindow(fullscreen = false, frameless = true, class = "")
  result.gc.gc = globals.display.XCreateGC(result.handle, GCForeground or GCBackground, result.gc.gcv.addr)
  result.initPopupState(parent, placement, grab)
  let parentPos = globals.absolutePos(parent.handle)
  let bounds = globals.popupConstraintBounds(parentPos + placement.anchorRectPos)
  let rect = resolvePopupRect(
    parentPos,
    bounds.pos,
    bounds.size,
    placement,
  )
  if result.m_size != rect.size:
    result.m_size = rect.size
  result.pos = rect.pos

proc setSoftwarePresentEnabled*(window: WindowX11SoftwareRendering, enabled: bool) =
  window.softwarePresentEnabled = enabled
