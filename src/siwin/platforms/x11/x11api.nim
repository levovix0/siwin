import std/dynlib
import ../../siwindefs

# Types and constants used by the x11 backend. They mirror the declarations
# from <X11/X.h>, <X11/Xlib.h>, <X11/Xutil.h> and <X11/Xrender.h> so that the
# backend does not depend on an external x11 bindings package.

type
  # <X11/X.h> basic types
  XID* = culong
  PXID* = ptr XID

  Atom* = culong
  PAtom* = ptr Atom

  VisualID* = culong
  PVisualID* = ptr VisualID

  Time* = culong
  PTime* = ptr Time

  Window* = XID
  PWindow* = ptr Window

  Drawable* = XID
  PDrawable* = ptr Drawable

  Font* = XID
  PFont* = ptr Font

  Pixmap* = XID
  PPixmap* = ptr Pixmap

  Cursor* = XID
  PCursor* = ptr Cursor

  Colormap* = XID
  PColormap* = ptr Colormap

  GContext* = XID
  PGContext* = ptr GContext

  KeySym* = culong
  PKeySym* = ptr KeySym

  KeyCode* = char
  PKeyCode* = ptr KeyCode

  # <X11/Xlib.h> pointer helpers
  cunsigned* = cint
  Pcint* = ptr cint
  PPcint* = ptr Pcint
  PPcuchar* = ptr ptr uint8
  PWideChar* = ptr int16
  PPChar* = ptr cstring
  Pculong* = ptr culong
  Pcuchar* = cstring
  Pcuint* = ptr cuint

  XPointer* = ptr char
  XBool* = cint
  PBool* = ptr XBool
  Status* = cint
  PStatus* = ptr Status

  PXExtData* = ptr XExtData
  XExtData* = object
    number*: cint
    next*: PXExtData
    free_private*: proc (extension: PXExtData): cint {.cdecl.}
    private_data*: XPointer

  PXGCValues* = ptr XGCValues
  XGCValues* = object
    function*: cint
    plane_mask*: culong
    foreground*: culong
    background*: culong
    line_width*: cint
    line_style*: cint
    cap_style*: cint
    join_style*: cint
    fill_style*: cint
    fill_rule*: cint
    arc_mode*: cint
    tile*: Pixmap
    stipple*: Pixmap
    ts_x_origin*: cint
    ts_y_origin*: cint
    font*: Font
    subwindow_mode*: cint
    graphics_exposures*: XBool
    clip_x_origin*: cint
    clip_y_origin*: cint
    clip_mask*: Pixmap
    dash_offset*: cint
    dashes*: cchar

  PXGC* = ptr XGC
  XGC* = object
  GC* = PXGC
  PGC* = ptr GC

  PVisual* = ptr Visual
  Visual* = object
    ext_data*: PXExtData
    visualid*: VisualID
    c_class*: cint
    red_mask*, green_mask*, blue_mask*: culong
    bits_per_rgb*: cint
    map_entries*: cint

  PDepth* = ptr Depth
  Depth* = object
    depth*: cint
    nvisuals*: cint
    visuals*: PVisual

  PXDisplay* = ptr XDisplay
  XDisplay* = object
  Display* = XDisplay
  PDisplay* = ptr Display

  PScreen* = ptr Screen
  Screen* = object
    ext_data*: PXExtData
    display*: PXDisplay
    root*: Window
    width*, height*: cint
    mwidth*, mheight*: cint
    ndepths*: cint
    depths*: PDepth
    root_depth*: cint
    root_visual*: PVisual
    default_gc*: GC
    cmap*: Colormap
    white_pixel*: culong
    black_pixel*: culong
    max_maps*, min_maps*: cint
    backing_store*: cint
    save_unders*: XBool
    root_input_mask*: clong

  PScreenFormat* = ptr ScreenFormat
  ScreenFormat* = object
    ext_data*: PXExtData
    depth*: cint
    bits_per_pixel*: cint
    scanline_pad*: cint

  PXSetWindowAttributes* = ptr XSetWindowAttributes
  XSetWindowAttributes* = object
    background_pixmap*: Pixmap
    background_pixel*: culong
    border_pixmap*: Pixmap
    border_pixel*: culong
    bit_gravity*: cint
    win_gravity*: cint
    backing_store*: cint
    backing_planes*: culong
    backing_pixel*: culong
    save_under*: XBool
    event_mask*: clong
    do_not_propagate_mask*: clong
    override_redirect*: XBool
    colormap*: Colormap
    cursor*: Cursor

  PXWindowAttributes* = ptr XWindowAttributes
  XWindowAttributes* = object
    x*, y*: cint
    width*, height*: cint
    border_width*: cint
    depth*: cint
    visual*: PVisual
    root*: Window
    c_class*: cint
    bit_gravity*: cint
    win_gravity*: cint
    backing_store*: cint
    backing_planes*: culong
    backing_pixel*: culong
    save_under*: XBool
    colormap*: Colormap
    map_installed*: XBool
    map_state*: cint
    all_event_masks*: clong
    your_event_mask*: clong
    do_not_propagate_mask*: clong
    override_redirect*: XBool
    screen*: PScreen

  XImageFuncs* = object
    create_image*: proc (display: PXDisplay, visual: PVisual, format: cuint, depth: cint,
        x: cint, data: cstring, width: cuint, height: cuint, bits_per_pixel: cint,
        scanline_pad: cint): PXImage {.cdecl.}
    destroy_image*: proc (image: PXImage): cint {.cdecl.}
    get_pixel*: proc (image: PXImage, x: cint, y: cint): culong {.cdecl.}
    put_pixel*: proc (image: PXImage, x: cint, y: cint, pixel: culong): cint {.cdecl.}
    sub_image*: proc (image: PXImage, x: cint, y: cint, width: cuint,
        height: cuint): PXImage {.cdecl.}
    add_pixel*: proc (image: PXImage, pixel: clong): cint {.cdecl.}

  PXImage* = ptr XImage
  XImage* = object
    width*, height*: cint
    xoffset*: cint
    format*: cint
    data*: cstring
    byte_order*: cint
    bitmap_unit*: cint
    bitmap_bit_order*: cint
    bitmap_pad*: cint
    depth*: cint
    bytes_per_line*: cint
    bits_per_pixel*: cint
    red_mask*: culong
    green_mask*: culong
    blue_mask*: culong
    obdata*: XPointer
    f*: XImageFuncs

  PXWindowChanges* = ptr XWindowChanges
  XWindowChanges* = object
    x*, y*: cint
    width*, height*: cint
    border_width*: cint
    sibling*: Window
    stack_mode*: cint

  PXColor* = ptr XColor
  XColor* = object
    pixel*: culong
    red*, green*, blue*: cushort
    flags*: cchar
    pad*: cchar

  XrmHashBucketRec* = object
  PXrmHashBucketRec* = ptr XrmHashBucketRec

  # <X11/Xlib.h> events
  PXAnyEvent* = ptr XAnyEvent
  XAnyEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window

  PXKeyEvent* = ptr XKeyEvent
  XKeyEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    root*: Window
    subwindow*: Window
    time*: Time
    x*, y*: cint
    x_root*, y_root*: cint
    state*: cuint
    keycode*: cuint
    same_screen*: XBool

  XKeyPressedEvent* = XKeyEvent
  PXKeyPressedEvent* = ptr XKeyPressedEvent

  XKeyReleasedEvent* = XKeyEvent
  PXKeyReleasedEvent* = ptr XKeyReleasedEvent

  PXButtonEvent* = ptr XButtonEvent
  XButtonEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    root*: Window
    subwindow*: Window
    time*: Time
    x*, y*: cint
    x_root*, y_root*: cint
    state*: cuint
    button*: cuint
    same_screen*: XBool

  PXButtonPressedEvent* = ptr XButtonPressedEvent
  XButtonPressedEvent* = XButtonEvent

  PXButtonReleasedEvent* = ptr XButtonReleasedEvent
  XButtonReleasedEvent* = XButtonEvent

  PXMotionEvent* = ptr XMotionEvent
  XMotionEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    root*: Window
    subwindow*: Window
    time*: Time
    x*, y*: cint
    x_root*, y_root*: cint
    state*: cuint
    is_hint*: cchar
    same_screen*: XBool

  PXPointerMovedEvent* = ptr XPointerMovedEvent
  XPointerMovedEvent* = XMotionEvent

  PXCrossingEvent* = ptr XCrossingEvent
  XCrossingEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    root*: Window
    subwindow*: Window
    time*: Time
    x*, y*: cint
    x_root*, y_root*: cint
    mode*: cint
    detail*: cint
    same_screen*: XBool
    focus*: XBool
    state*: cuint

  PXEnterWindowEvent* = ptr XEnterWindowEvent
  XEnterWindowEvent* = XCrossingEvent

  PXLeaveWindowEvent* = ptr XLeaveWindowEvent
  XLeaveWindowEvent* = XCrossingEvent

  PXFocusChangeEvent* = ptr XFocusChangeEvent
  XFocusChangeEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    mode*: cint
    detail*: cint

  PXFocusInEvent* = ptr XFocusInEvent
  XFocusInEvent* = XFocusChangeEvent

  PXFocusOutEvent* = ptr XFocusOutEvent
  XFocusOutEvent* = XFocusChangeEvent

  PXKeymapEvent* = ptr XKeymapEvent
  XKeymapEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    key_vector*: array[0..31, cchar]

  PXExposeEvent* = ptr XExposeEvent
  XExposeEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    x*, y*: cint
    width*, height*: cint
    count*: cint

  PXGraphicsExposeEvent* = ptr XGraphicsExposeEvent
  XGraphicsExposeEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    drawable*: Drawable
    x*, y*: cint
    width*, height*: cint
    count*: cint
    major_code*: cint
    minor_code*: cint

  PXNoExposeEvent* = ptr XNoExposeEvent
  XNoExposeEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    drawable*: Drawable
    major_code*: cint
    minor_code*: cint

  PXVisibilityEvent* = ptr XVisibilityEvent
  XVisibilityEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    state*: cint

  PXCreateWindowEvent* = ptr XCreateWindowEvent
  XCreateWindowEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    parent*: Window
    window*: Window
    x*, y*: cint
    width*, height*: cint
    border_width*: cint
    override_redirect*: XBool

  PXDestroyWindowEvent* = ptr XDestroyWindowEvent
  XDestroyWindowEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window

  PXUnmapEvent* = ptr XUnmapEvent
  XUnmapEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    from_configure*: XBool

  PXMapEvent* = ptr XMapEvent
  XMapEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    override_redirect*: XBool

  PXMapRequestEvent* = ptr XMapRequestEvent
  XMapRequestEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    parent*: Window
    window*: Window

  PXReparentEvent* = ptr XReparentEvent
  XReparentEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    parent*: Window
    x*, y*: cint
    override_redirect*: XBool

  PXConfigureEvent* = ptr XConfigureEvent
  XConfigureEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    x*, y*: cint
    width*, height*: cint
    border_width*: cint
    above*: Window
    override_redirect*: XBool

  PXGravityEvent* = ptr XGravityEvent
  XGravityEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    x*, y*: cint

  PXResizeRequestEvent* = ptr XResizeRequestEvent
  XResizeRequestEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    width*, height*: cint

  PXConfigureRequestEvent* = ptr XConfigureRequestEvent
  XConfigureRequestEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    parent*: Window
    window*: Window
    x*, y*: cint
    width*, height*: cint
    border_width*: cint
    above*: Window
    detail*: cint
    value_mask*: culong

  PXCirculateEvent* = ptr XCirculateEvent
  XCirculateEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    event*: Window
    window*: Window
    place*: cint

  PXCirculateRequestEvent* = ptr XCirculateRequestEvent
  XCirculateRequestEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    parent*: Window
    window*: Window
    place*: cint

  PXPropertyEvent* = ptr XPropertyEvent
  XPropertyEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    atom*: Atom
    time*: Time
    state*: cint

  PXSelectionClearEvent* = ptr XSelectionClearEvent
  XSelectionClearEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    selection*: Atom
    time*: Time

  PXSelectionRequestEvent* = ptr XSelectionRequestEvent
  XSelectionRequestEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    owner*: Window
    requestor*: Window
    selection*: Atom
    target*: Atom
    property*: Atom
    time*: Time

  PXSelectionEvent* = ptr XSelectionEvent
  XSelectionEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    requestor*: Window
    selection*: Atom
    target*: Atom
    property*: Atom
    time*: Time

  PXColormapEvent* = ptr XColormapEvent
  XColormapEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    colormap*: Colormap
    c_new*: XBool
    state*: cint

  XClientMessageData* {.union.} = object
    b*: array[20, cchar]
    s*: array[10, cshort]
    l*: array[5, clong]

  PXClientMessageEvent* = ptr XClientMessageEvent
  XClientMessageEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    message_type*: Atom
    format*: cint
    data*: XClientMessageData

  PXMappingEvent* = ptr XMappingEvent
  XMappingEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    window*: Window
    request*: cint
    first_keycode*: cint
    count*: cint

  PXErrorEvent* = ptr XErrorEvent
  XErrorEvent* = object
    theType*: cint
    display*: PDisplay
    resourceid*: XID
    serial*: culong
    error_code*: uint8
    request_code*: uint8
    minor_code*: uint8

  PXGenericEvent* = ptr XGenericEvent
  XGenericEvent* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    extension*: cint
    evtype*: cint

  PXGenericEventCookie* = ptr XGenericEventCookie
  XGenericEventCookie* = object
    theType*: cint
    serial*: culong
    send_event*: XBool
    display*: PDisplay
    extension*: cint
    evtype*: cint
    cookie*: cuint
    data*: pointer

  PXEvent* = ptr XEvent
  XEvent* {.union.} = object
    theType*: cint
    xany*: XAnyEvent
    xkey*: XKeyEvent
    xbutton*: XButtonEvent
    xmotion*: XMotionEvent
    xcrossing*: XCrossingEvent
    xfocus*: XFocusChangeEvent
    xexpose*: XExposeEvent
    xgraphicsexpose*: XGraphicsExposeEvent
    xnoexpose*: XNoExposeEvent
    xvisibility*: XVisibilityEvent
    xcreatewindow*: XCreateWindowEvent
    xdestroywindow*: XDestroyWindowEvent
    xunmap*: XUnmapEvent
    xmap*: XMapEvent
    xmaprequest*: XMapRequestEvent
    xreparent*: XReparentEvent
    xconfigure*: XConfigureEvent
    xgravity*: XGravityEvent
    xresizerequest*: XResizeRequestEvent
    xconfigurerequest*: XConfigureRequestEvent
    xcirculate*: XCirculateEvent
    xcirculaterequest*: XCirculateRequestEvent
    xproperty*: XPropertyEvent
    xselectionclear*: XSelectionClearEvent
    xselectionrequest*: XSelectionRequestEvent
    xselection*: XSelectionEvent
    xcolormap*: XColormapEvent
    xclient*: XClientMessageEvent
    xmapping*: XMappingEvent
    xerror*: XErrorEvent
    xkeymap*: XKeymapEvent
    xgeneric*: XGenericEvent
    xcookie*: XGenericEventCookie
    pad*: array[0..23, clong]

  # <X11/Xlib.h> input methods
  XIM* = ptr object
  XIC* = ptr object

  chararr32* = array[0..31, char]

  # <X11/Xutil.h>
  CPoint* = object
    x*, y*: cint

  PXSizeHints* = ptr XSizeHints
  XSizeHints* = object
    flags*: clong
    x*, y*: cint
    width*, height*: cint
    min_width*, min_height*: cint
    max_width*, max_height*: cint
    width_inc*, height_inc*: cint
    min_aspect*, max_aspect*: CPoint
    base_width*, base_height*: cint
    win_gravity*: cint

  PXWMHints* = ptr XWMHints
  XWMHints* = object
    flags*: clong
    input*: XBool
    initial_state*: cint
    icon_pixmap*: Pixmap
    icon_window*: Window
    icon_x*, icon_y*: cint
    icon_mask*: Pixmap
    window_group*: XID

  PXClassHint* = ptr XClassHint
  XClassHint* = object
    res_name*: cstring
    res_class*: cstring

  PXVisualInfo* = ptr XVisualInfo
  XVisualInfo* = object
    visual*: PVisual
    visualid*: VisualID
    screen*: cint
    depth*: cint
    c_class*: cint
    red_mask*: culong
    green_mask*: culong
    blue_mask*: culong
    colormap_size*: cint
    bits_per_rgb*: cint

  # <X11/Xrender.h>
  PictFormat* = int32
  PPictFormat* = ptr PictFormat
  Glyph* = int32
  GlyphSet* = int32
  Picture* = int32

  XRenderDirectFormat* = object
    red*: int16
    redMask*: int16
    green*: int16
    greenMask*: int16
    blue*: int16
    blueMask*: int16
    alpha*: int16
    alphaMask*: int16

  PXRenderPictFormat* = ptr XRenderPictFormat
  XRenderPictFormat* = object
    id*: PictFormat
    thetype*: int32
    depth*: int32
    direct*: XRenderDirectFormat
    colormap*: Colormap

const
  # <X11/X.h>
  None* = 0
  ParentRelative* = 1
  CopyFromParent* = 0
  PointerWindow* = 0
  InputFocus* = 1
  PointerRoot* = 1
  AnyPropertyType* = 0
  CurrentTime* = 0
  NoSymbol* = 0
  NoEventMask* = 0

  # event masks
  KeyPressMask* = 1 shl 0
  KeyReleaseMask* = 1 shl 1
  ButtonPressMask* = 1 shl 2
  ButtonReleaseMask* = 1 shl 3
  EnterWindowMask* = 1 shl 4
  LeaveWindowMask* = 1 shl 5
  PointerMotionMask* = 1 shl 6
  PointerMotionHintMask* = 1 shl 7
  Button1MotionMask* = 1 shl 8
  Button2MotionMask* = 1 shl 9
  Button3MotionMask* = 1 shl 10
  Button4MotionMask* = 1 shl 11
  Button5MotionMask* = 1 shl 12
  ButtonMotionMask* = 1 shl 13
  KeymapStateMask* = 1 shl 14
  ExposureMask* = 1 shl 15
  VisibilityChangeMask* = 1 shl 16
  StructureNotifyMask* = 1 shl 17
  ResizeRedirectMask* = 1 shl 18
  SubstructureNotifyMask* = 1 shl 19
  SubstructureRedirectMask* = 1 shl 20
  FocusChangeMask* = 1 shl 21
  PropertyChangeMask* = 1 shl 22
  ColormapChangeMask* = 1 shl 23
  OwnerGrabButtonMask* = 1 shl 24

  # event types (<X11/X.h>)
  KeyPress* = 2
  KeyRelease* = 3
  ButtonPress* = 4
  ButtonRelease* = 5
  MotionNotify* = 6
  EnterNotify* = 7
  LeaveNotify* = 8
  FocusIn* = 9
  FocusOut* = 10
  KeymapNotify* = 11
  Expose* = 12
  GraphicsExpose* = 13
  NoExpose* = 14
  VisibilityNotify* = 15
  CreateNotify* = 16
  DestroyNotify* = 17
  UnmapNotify* = 18
  MapNotify* = 19
  MapRequest* = 20
  ReparentNotify* = 21
  ConfigureNotify* = 22
  ConfigureRequest* = 23
  GravityNotify* = 24
  ResizeRequest* = 25
  CirculateNotify* = 26
  CirculateRequest* = 27
  PropertyNotify* = 28
  SelectionClear* = 29
  SelectionRequest* = 30
  SelectionNotify* = 31
  ColormapNotify* = 32
  ClientMessage* = 33
  MappingNotify* = 34
  GenericEvent* = 35
  LastEvent* = 36

  # modifier masks
  ShiftMask* = 1 shl 0
  LockMask* = 1 shl 1
  ControlMask* = 1 shl 2
  Mod1Mask* = 1 shl 3
  Mod2Mask* = 1 shl 4
  Mod3Mask* = 1 shl 5
  Mod4Mask* = 1 shl 6
  Mod5Mask* = 1 shl 7
  Button1Mask* = 1 shl 8
  Button2Mask* = 1 shl 9
  Button3Mask* = 1 shl 10
  Button4Mask* = 1 shl 11
  Button5Mask* = 1 shl 12
  AnyModifier* = 1 shl 15

  # buttons
  Button1* = 1
  Button2* = 2
  Button3* = 3
  Button4* = 4
  Button5* = 5

  # window attributes masks
  CWBackPixmap* = 1 shl 0
  CWBackPixel* = 1 shl 1
  CWBorderPixmap* = 1 shl 2
  CWBorderPixel* = 1 shl 3
  CWBitGravity* = 1 shl 4
  CWWinGravity* = 1 shl 5
  CWBackingStore* = 1 shl 6
  CWBackingPlanes* = 1 shl 7
  CWBackingPixel* = 1 shl 8
  CWOverrideRedirect* = 1 shl 9
  CWSaveUnder* = 1 shl 10
  CWEventMask* = 1 shl 11
  CWDontPropagate* = 1 shl 12
  CWColormap* = 1 shl 13
  CWCursor* = 1 shl 14

  # graphics context masks
  GCForeground* = 1 shl 2
  GCBackground* = 1 shl 3
  GCLineWidth* = 1 shl 4
  GCLineStyle* = 1 shl 5
  GCCapStyle* = 1 shl 6
  GCJoinStyle* = 1 shl 7
  GCFillStyle* = 1 shl 8
  GCFillRule* = 1 shl 9
  GCTile* = 1 shl 10
  GCStipple* = 1 shl 11
  GCTileStipXOrigin* = 1 shl 12
  GCTileStipYOrigin* = 1 shl 13
  GCFont* = 1 shl 14
  GCSubwindowMode* = 1 shl 15
  GCGraphicsExposures* = 1 shl 16
  GCClipXOrigin* = 1 shl 17
  GCClipYOrigin* = 1 shl 18
  GCClipMask* = 1 shl 19
  GCDashOffset* = 1 shl 20
  GCDashList* = 1 shl 21
  GCArcMode* = 1 shl 22

  # misc
  PropModeReplace* = 0
  PropModePrepend* = 1
  PropModeAppend* = 2
  InputOutput* = 1
  InputOnly* = 2
  TrueColor* = 4
  DirectColor* = 5
  StaticGray* = 0
  GrayScale* = 1
  StaticColor* = 2
  PseudoColor* = 3
  ZPixmap* = 2
  XYPixmap* = 1
  XYBitmap* = 0
  AllocNone* = 0
  AllocAll* = 1
  LSBFirst* = 0
  MSBFirst* = 1

  # <X11/Xutil.h> size hint flags
  USPosition* = 1 shl 0
  USSize* = 1 shl 1
  PPosition* = 1 shl 2
  PSize* = 1 shl 3
  PMinSize* = 1 shl 4
  PMaxSize* = 1 shl 5
  PResizeInc* = 1 shl 6
  PAspect* = 1 shl 7
  PBaseSize* = 1 shl 8
  PWinGravity* = 1 shl 9

  # <X11/Xutil.h> WM hints flags
  InputHint* = 1 shl 0
  StateHint* = 1 shl 1
  IconPixmapHint* = 1 shl 2
  IconWindowHint* = 1 shl 3
  IconPositionHint* = 1 shl 4
  IconMaskHint* = 1 shl 5
  WindowGroupHint* = 1 shl 6
  XUrgencyHint* = 1 shl 8
  NormalState* = 1
  IconicState* = 3

  # <X11/Xutil.h> visual masks
  VisualNoMask* = 0
  VisualIDMask* = 1
  VisualScreenMask* = 2
  VisualDepthMask* = 4
  VisualClassMask* = 8

  # <X11/Xlib.h> input method attributes
  XNClientWindow* = "clientWindow"
  XNFocusWindow* = "focusWindow"
  XNInputStyle* = "inputStyle"
  XIMPreeditCallbacks* = 0x00000002
  XIMPreeditPosition* = 0x00000004
  XIMPreeditNothing* = 0x00000008
  XIMPreeditNone* = 0x00000010
  XIMStatusNothing* = 0x00000400

  # <X11/cursorfont.h> shapes used for resize edges
  XC_ll_angle* = 76
  XC_lr_angle* = 78
  XC_ul_angle* = 144
  XC_ur_angle* = 148

  # <X11/cursorfont.h> cursor shapes used by the backend
  XC_center_ptr* = 22
  XC_fleur* = 52
  XC_hand1* = 58
  XC_hand2* = 60
  XC_left_ptr* = 68
  XC_right_ptr* = 94
  XC_sb_h_double_arrow* = 108
  XC_sb_v_double_arrow* = 116
  XC_tcross* = 130
  XC_watch* = 150
  XC_xterm* = 152

  # <X11/keysymdef.h> keysyms used for keyboard mapping
  XK_Shift_L* = KeySym(0x0000FFE1)
  XK_Shift_R* = KeySym(0x0000FFE2)
  XK_Control_L* = KeySym(0x0000FFE3)
  XK_Control_R* = KeySym(0x0000FFE4)
  XK_Alt_L* = KeySym(0x0000FFE9)
  XK_Alt_R* = KeySym(0x0000FFEA)
  XK_Super_L* = KeySym(0x0000FFEB)
  XK_Super_R* = KeySym(0x0000FFEC)
  XK_Menu* = KeySym(0x0000FF67)
  XK_Escape* = KeySym(0x0000FF1B)
  XK_semicolon* = KeySym(0x0000003B)
  XK_slash* = KeySym(0x0000002F)
  XK_equal* = KeySym(0x0000003D)
  XK_minus* = KeySym(0x0000002D)
  XK_bracketleft* = KeySym(0x0000005B)
  XK_bracketright* = KeySym(0x0000005D)
  XK_comma* = KeySym(0x0000002C)
  XK_period* = KeySym(0x0000002E)
  XK_apostrophe* = KeySym(0x00000027)
  XK_backslash* = KeySym(0x0000005C)
  XK_grave* = KeySym(0x00000060)
  XK_space* = KeySym(0x00000020)
  XK_Return* = KeySym(0x0000FF0D)
  XK_KP_Enter* = KeySym(0x0000FF8D)
  XK_BackSpace* = KeySym(0x0000FF08)
  XK_Tab* = KeySym(0x0000FF09)
  XK_Prior* = KeySym(0x0000FF55)
  XK_Next* = KeySym(0x0000FF56)
  XK_End* = KeySym(0x0000FF57)
  XK_Home* = KeySym(0x0000FF50)
  XK_Insert* = KeySym(0x0000FF63)
  XK_Delete* = KeySym(0x0000FFFF)
  XK_KP_Add* = KeySym(0x0000FFAB)
  XK_KP_Subtract* = KeySym(0x0000FFAD)
  XK_KP_Multiply* = KeySym(0x0000FFAA)
  XK_KP_Divide* = KeySym(0x0000FFAF)
  XK_Caps_Lock* = KeySym(0x0000FFE5)
  XK_Num_Lock* = KeySym(0x0000FF7F)
  XK_Scroll_Lock* = KeySym(0x0000FF14)
  XK_Print* = KeySym(0x0000FF61)
  XK_KP_Separator* = KeySym(0x0000FFAC)
  XK_Pause* = KeySym(0x0000FF13)
  XK_F1* = KeySym(0x0000FFBE)
  XK_F2* = KeySym(0x0000FFBF)
  XK_F3* = KeySym(0x0000FFC0)
  XK_F4* = KeySym(0x0000FFC1)
  XK_F5* = KeySym(0x0000FFC2)
  XK_F6* = KeySym(0x0000FFC3)
  XK_F7* = KeySym(0x0000FFC4)
  XK_F8* = KeySym(0x0000FFC5)
  XK_F9* = KeySym(0x0000FFC6)
  XK_F10* = KeySym(0x0000FFC7)
  XK_F11* = KeySym(0x0000FFC8)
  XK_F12* = KeySym(0x0000FFC9)
  XK_F13* = KeySym(0x0000FFCA)
  XK_F14* = KeySym(0x0000FFCB)
  XK_F15* = KeySym(0x0000FFCC)
  XK_Left* = KeySym(0x0000FF51)
  XK_Right* = KeySym(0x0000FF53)
  XK_Up* = KeySym(0x0000FF52)
  XK_Down* = KeySym(0x0000FF54)
  XK_KP_Insert* = KeySym(0x0000FF9E)
  XK_KP_End* = KeySym(0x0000FF9C)
  XK_KP_Down* = KeySym(0x0000FF99)
  XK_KP_Page_Down* = KeySym(0x0000FF9B)
  XK_KP_Left* = KeySym(0x0000FF96)
  XK_KP_Begin* = KeySym(0x0000FF9D)
  XK_KP_Right* = KeySym(0x0000FF98)
  XK_KP_Home* = KeySym(0x0000FF95)
  XK_KP_Up* = KeySym(0x0000FF97)
  XK_KP_Page_Up* = KeySym(0x0000FF9A)
  XK_a* = KeySym(0x00000061)
  XK_b* = KeySym(0x00000062)
  XK_c* = KeySym(0x00000063)
  XK_d* = KeySym(0x00000064)
  XK_e* = KeySym(0x00000065)
  XK_f* = KeySym(0x00000066)
  XK_g* = KeySym(0x00000067)
  XK_h* = KeySym(0x00000068)
  XK_i* = KeySym(0x00000069)
  XK_j* = KeySym(0x0000006A)
  XK_k* = KeySym(0x0000006B)
  XK_l* = KeySym(0x0000006C)
  XK_m* = KeySym(0x0000006D)
  XK_n* = KeySym(0x0000006E)
  XK_o* = KeySym(0x0000006F)
  XK_p* = KeySym(0x00000070)
  XK_q* = KeySym(0x00000071)
  XK_r* = KeySym(0x00000072)
  XK_s* = KeySym(0x00000073)
  XK_t* = KeySym(0x00000074)
  XK_u* = KeySym(0x00000075)
  XK_v* = KeySym(0x00000076)
  XK_w* = KeySym(0x00000077)
  XK_x* = KeySym(0x00000078)
  XK_y* = KeySym(0x00000079)
  XK_z* = KeySym(0x0000007A)
  XK_0* = KeySym(0x00000030)
  XK_1* = KeySym(0x00000031)
  XK_2* = KeySym(0x00000032)
  XK_3* = KeySym(0x00000033)
  XK_4* = KeySym(0x00000034)
  XK_5* = KeySym(0x00000035)
  XK_6* = KeySym(0x00000036)
  XK_7* = KeySym(0x00000037)
  XK_8* = KeySym(0x00000038)
  XK_9* = KeySym(0x00000039)

  # <X11/Xatom.h> predefined atoms used by the backend
  XA_ATOM* = Atom(4)
  XA_CARDINAL* = Atom(6)
  XA_INTEGER* = Atom(19)
  XA_PIXMAP* = Atom(20)
  XA_STRING* = Atom(31)

let
  libX11Handle* = loadLibPattern(when defined(macosx): "libX11.(dylib|so)" else: "libX11.so(|.6)")
  libXextHandle* = loadLibPattern(when defined(macosx): "libXext.(dylib|so)" else: "libXext.so(|.6)")
  libXcursorHandle* = loadLibPattern(when defined(macosx): "libXcursor.(dylib|so)" else: "libXcursor.so(|.1)")
  libXrenderHandle* = loadLibPattern(when defined(macosx): "libXrender.(dylib|so)" else: "libXrender.so(|.1)")

  # The Xlib/XCB bridge is only needed by callers using XCB surfaces.
  libX11XcbHandle* = loadLibPattern(when defined(macosx): "libX11-xcb.(dylib|so)" else: "libX11-xcb.so(|.1)")


siwin_loadDynlibIfExists libX11XcbHandle:
  proc XGetXCBConnection*(display: PDisplay): pointer {.raises: [].}


proc x11XcbAvailable*(): bool =
  XGetXCBConnection != nil

proc x11XcbConnection*(display: PDisplay): pointer =
  ## Borrows the XCB connection for an Xlib display. Returns nil for a nil
  ## display or when the optional Xlib/XCB bridge is unavailable.
  if display != nil and x11XcbAvailable():
    result = XGetXCBConnection(display)


siwin_loadDynlibIfExists libX11Handle:
  proc XOpenDisplay*(display_name: cstring): PDisplay {.raises: [].}
  proc XCloseDisplay*(display: PDisplay): cint {.raises: [].}
  proc XConnectionNumber*(display: PDisplay): cint {.raises: [].}
  proc XFlush*(display: PDisplay): cint {.raises: [].}
  proc XSync*(display: PDisplay, `discard`: XBool): cint {.raises: [].}
  proc XNextEvent*(display: PDisplay, event_return: PXEvent): cint {.raises: [].}
  proc XPending*(display: PDisplay): cint {.raises: [].}
  proc XFree*(data: pointer): cint {.raises: [].}
  proc XDefaultScreen*(display: PDisplay): cint {.raises: [].}
  proc XDefaultRootWindow*(display: PDisplay): Window {.raises: [].}
  proc XBlackPixel*(display: PDisplay, screen_number: cint): culong {.raises: [].}
  proc XWhitePixel*(display: PDisplay, screen_number: cint): culong {.raises: [].}
  proc XDefaultDepth*(display: PDisplay, screen_number: cint): cint {.raises: [].}
  proc XBitmapUnit*(display: PDisplay): cint {.raises: [].}
  proc XScreenCount*(display: PDisplay): cint {.raises: [].}
  proc XScreenOfDisplay*(display: PDisplay, screen_number: cint): PScreen {.raises: [].}

  proc XCreateSimpleWindow*(
    display: PDisplay,
    parent: Window,
    x: cint,
    y: cint,
    width: cuint,
    height: cuint,
    border_width: cuint,
    border: culong,
    background: culong,
  ): Window {.raises: [].}
  proc XCreateWindow*(
    display: PDisplay,
    parent: Window,
    x: cint,
    y: cint,
    width: cuint,
    height: cuint,
    border_width: cuint,
    depth: cint,
    `class`: cuint,
    visual: PVisual,
    valuemask: culong,
    attributes: PXSetWindowAttributes,
  ): Window {.raises: [].}
  proc XDestroyWindow*(display: PDisplay, w: Window): cint {.raises: [].}
  proc XRootWindow*(display: PDisplay, screen_number: cint): Window {.raises: [].}
  proc XMapWindow*(display: PDisplay, w: Window): cint {.raises: [].}
  proc XMapRaised*(display: PDisplay, w: Window): cint {.raises: [].}
  proc XUnmapWindow*(display: PDisplay, w: Window): cint {.raises: [].}
  proc XRaiseWindow*(display: PDisplay, w: Window): cint {.raises: [].}
  proc XIconifyWindow*(display: PDisplay, w: Window, screen_number: cint): Status {.raises: [].}
  proc XMoveWindow*(
    display: PDisplay, w: Window, x: cint, y: cint
  ): cint {.raises: [].}
  proc XResizeWindow*(
    display: PDisplay, w: Window, width: cuint, height: cuint
  ): cint {.raises: [].}

  proc XGetWindowAttributes*(
    display: PDisplay, w: Window, window_attributes_return: PXWindowAttributes
  ): Status {.raises: [].}
  proc XGetGeometry*(
    display: PDisplay,
    d: Drawable,
    root_return: PWindow,
    x_return: Pcint,
    y_return: Pcint,
    width_return: Pcuint,
    height_return: Pcuint,
    border_width_return: Pcuint,
    depth_return: Pcuint,
  ): Status {.raises: [].}
  proc XTranslateCoordinates*(
    display: PDisplay,
    src_w: Window,
    dest_w: Window,
    src_x: cint,
    src_y: cint,
    dest_x_return: Pcint,
    dest_y_return: Pcint,
    child_return: PWindow,
  ): XBool {.raises: [].}
  proc XSelectInput*(display: PDisplay, w: Window, event_mask: clong): cint {.raises: [].}
  proc XSendEvent*(
    display: PDisplay, w: Window, propagate: XBool, event_mask: clong, event_send: PXEvent
  ): Status {.raises: [].}

  proc XInternAtom*(display: PDisplay, atom_name: cstring, only_if_exists: XBool): Atom {.raises: [].}
  proc XGetAtomName*(display: PDisplay, atom: Atom): cstring {.raises: [].}
  proc XChangeProperty*(
    display: PDisplay,
    w: Window,
    property: Atom,
    `type`: Atom,
    format: cint,
    mode: cint,
    data: Pcuchar,
    nelements: cint,
  ): cint {.raises: [].}
  proc XClearArea*(display: PDisplay, w: Window, x: cint, y: cint, width: cuint, height: cuint, exposures: XBool): cint {.raises: [].}
  proc XDeleteProperty*(display: PDisplay, w: Window, property: Atom): cint {.raises: [].}
  proc XGetWindowProperty*(
    display: PDisplay,
    w: Window,
    property: Atom,
    long_offset: clong,
    long_length: clong,
    delete: XBool,
    req_type: Atom,
    actual_type_return: PAtom,
    actual_format_return: Pcint,
    nitems_return: Pculong,
    bytes_after_return: Pculong,
    prop_return: PPcuchar,
  ): cint {.raises: [].}
  proc XGetSelectionOwner*(display: PDisplay, selection: Atom): Window {.raises: [].}
  proc XSetSelectionOwner*(
    display: PDisplay, selection: Atom, owner: Window, time: Time
  ): cint {.raises: [].}
  proc XConvertSelection*(
    display: PDisplay, selection: Atom, target: Atom, property: Atom, requestor: Window, time: Time
  ): cint {.raises: [].}

  proc XCreateGC*(
    display: PDisplay, d: Drawable, valuemask: culong, values: PXGCValues
  ): GC {.raises: [].}
  proc XFreeGC*(display: PDisplay, gc: GC): cint {.raises: [].}
  proc XCreatePixmap*(
    display: PDisplay, d: Drawable, width: cuint, height: cuint, depth: cuint
  ): Pixmap {.raises: [].}
  proc XFreePixmap*(display: PDisplay, pixmap: Pixmap): cint {.raises: [].}
  proc XCreateBitmapFromData*(
    display: PDisplay, d: Drawable, data: cstring, width: cuint, height: cuint
  ): Pixmap {.raises: [].}
  proc XCreateColormap*(
    display: PDisplay, w: Window, visual: PVisual, alloc: cint
  ): Colormap {.raises: [].}
  proc XPutImage*(
    display: PDisplay,
    d: Drawable,
    gc: GC,
    image: PXImage,
    src_x: cint,
    src_y: cint,
    dest_x: cint,
    dest_y: cint,
    width: cuint,
    height: cuint,
  ): cint {.raises: [].}

  proc XCreateFontCursor*(display: PDisplay, shape: cuint): Cursor {.raises: [].}
  proc XCreatePixmapCursor*(
    display: PDisplay,
    source: Pixmap,
    mask: Pixmap,
    foreground_color: PXColor,
    background_color: PXColor,
    x: cuint,
    y: cuint,
  ): Cursor {.raises: [].}
  proc XFreeCursor*(display: PDisplay, cursor: Cursor): cint {.raises: [].}
  proc XDefineCursor*(display: PDisplay, w: Window, cursor: Cursor): cint {.raises: [].}

  proc XQueryKeymap*(display: PDisplay, keys_return: chararr32): cint {.raises: [].}
  proc XKeycodeToKeysym*(display: PDisplay, keycode: KeyCode, index: cint): KeySym {.raises: [].}
  proc XLookupKeysym*(key_event: PXKeyEvent, index: cint): KeySym {.raises: [].}
  proc XQueryPointer*(
    display: PDisplay,
    w: Window,
    root_return: PWindow,
    child_return: PWindow,
    root_x_return: Pcint,
    root_y_return: Pcint,
    win_x_return: Pcint,
    win_y_return: Pcint,
    mask_return: Pcuint,
  ): XBool {.raises: [].}
  proc XUngrabPointer*(display: PDisplay, time: Time): cint {.raises: [].}

  proc XOpenIM*(
    dpy: PDisplay, rdb: PXrmHashBucketRec, res_name: cstring, res_class: cstring
  ): XIM {.raises: [].}
  proc XCloseIM*(im: XIM): Status {.varargs, raises: [].}
  proc XCreateIC*(im: XIM): XIC {.varargs, raises: [].}
  proc XDestroyIC*(ic: XIC) {.raises: [].}
  proc XSetICFocus*(ic: XIC) {.raises: [].}
  proc XUnsetICFocus*(ic: XIC) {.raises: [].}
  proc Xutf8LookupString*(
    ic: XIC,
    event: PXKeyPressedEvent,
    buffer_return: cstring,
    bytes_buffer: cint,
    keysym_return: PKeySym,
    status_return: PStatus,
  ): cint {.raises: [].}

  proc XGetVisualInfo*(
    display: PDisplay, vinfo_mask: clong, vinfo_template: PXVisualInfo, nitems_return: Pcint
  ): PXVisualInfo {.raises: [].}
  proc XMatchVisualInfo*(
    display: PDisplay, screen: cint, depth: cint, `class`: cint, vinfo_return: PXVisualInfo
  ): Status {.raises: [].}
  proc XVisualIDFromVisual*(visual: PVisual): VisualID {.raises: [].}

  proc XGetDefault*(display: PDisplay, program: cstring, option: cstring): cstring {.raises: [].}
  proc XGetNormalHints*(display: PDisplay, w: Window, hints_return: PXSizeHints): Status {.raises: [].}
  proc XSetNormalHints*(display: PDisplay, w: Window, hints: PXSizeHints): cint {.raises: [].}
  proc XSetClassHint*(display: PDisplay, w: Window, class_hints: PXClassHint): cint {.raises: [].}
  proc XSetWMHints*(display: PDisplay, w: Window, wm_hints: PXWMHints): cint {.raises: [].}
  proc XSetWMProtocols*(
    display: PDisplay, w: Window, protocols: PAtom, count: cint
  ): Status {.raises: [].}
  proc XSetTransientForHint*(display: PDisplay, w: Window, prop_window: Window): cint {.raises: [].}
  proc Xutf8SetWMProperties*(
    display: PDisplay,
    w: Window,
    window_name: cstring,
    icon_name: cstring,
    argv: PPChar,
    argc: cint,
    normal_hints: PXSizeHints,
    wm_hints: PXWMHints,
    class_hints: PXClassHint,
  ) {.raises: [].}


proc getWindowVisualInfo*(display: PDisplay, window: Drawable): XVisualInfo =
  ## Returns the visual info for an existing X11 window. The Xlib allocation
  ## is freed internally; the returned visual pointer is borrowed from display.
  ## Raises OSError when the entry points are unavailable or the query fails.
  if XGetWindowAttributes == nil or XVisualIDFromVisual == nil or
      XGetVisualInfo == nil or XFree == nil:
    raise OSError.newException("X11 visual query entry points are unavailable")

  var attributes: XWindowAttributes
  if XGetWindowAttributes(display, window, attributes.addr) == 0:
    raise OSError.newException("Failed to query X11 window attributes")

  var
    visual = XVisualInfo(visualid: XVisualIDFromVisual(attributes.visual))
    count: cint
  let visuals = XGetVisualInfo(display, VisualIDMask.clong, visual.addr, count.addr)
  if visuals == nil:
    raise OSError.newException("Failed to resolve X11 window visual")
  defer:
    discard XFree(visuals)
  if count <= 0:
    raise OSError.newException("Failed to resolve X11 window visual")
  result = visuals[]

proc x11Available*(): bool =
  libX11Handle != nil and XChangeProperty != nil and XCloseDisplay != nil and
    XCloseIM != nil and XConnectionNumber != nil and XConvertSelection != nil and
    XCreateBitmapFromData != nil and XCreateColormap != nil and XCreateFontCursor != nil and
    XCreateGC != nil and XCreateIC != nil and XCreatePixmap != nil and
    XCreatePixmapCursor != nil and XCreateSimpleWindow != nil and XCreateWindow != nil and
    XDefineCursor != nil and XDeleteProperty != nil and XDestroyIC != nil and
    XDestroyWindow != nil and XFlush != nil and XFree != nil and XFreeCursor != nil and
    XFreeGC != nil and XFreePixmap != nil and XGetAtomName != nil and XGetDefault != nil and
    XGetGeometry != nil and XGetSelectionOwner != nil and XGetVisualInfo != nil and
    XGetWindowAttributes != nil and XGetWindowProperty != nil and XIconifyWindow != nil and
    XInternAtom != nil and XKeycodeToKeysym != nil and XLookupKeysym != nil and
    XMapRaised != nil and XMapWindow != nil and XNextEvent != nil and XMoveWindow != nil and
    XOpenDisplay != nil and XOpenIM != nil and XPending != nil and XPutImage != nil and
    XQueryKeymap != nil and XQueryPointer != nil and XRaiseWindow != nil and
    XResizeWindow != nil and XRootWindow != nil and XSelectInput != nil and
    XSendEvent != nil and XSetICFocus != nil and XSetSelectionOwner != nil and
    XSetTransientForHint != nil and XSetWMProtocols != nil and XSync != nil and
    XTranslateCoordinates != nil and XUngrabPointer != nil and XUnmapWindow != nil and
    XUnsetICFocus != nil and XVisualIDFromVisual != nil and Xutf8LookupString != nil and
    XGetNormalHints != nil and XMatchVisualInfo != nil and XSetClassHint != nil and
    XSetNormalHints != nil and XSetWMHints != nil and Xutf8SetWMProperties != nil and
    XDefaultScreen != nil and XDefaultRootWindow != nil and XBlackPixel != nil and
    XWhitePixel != nil and XDefaultDepth != nil and XBitmapUnit != nil and
    XScreenCount != nil and XScreenOfDisplay != nil


# Field-call style helpers mirroring the Xlib convenience wrappers.

proc DefaultScreen*(dpy: PDisplay): cint =
  XDefaultScreen(dpy)

proc DefaultRootWindow*(dpy: PDisplay): Window =
  XDefaultRootWindow(dpy)

proc BlackPixel*(dpy: PDisplay, screenNumber: cint): culong =
  XBlackPixel(dpy, screenNumber)

proc WhitePixel*(dpy: PDisplay, screenNumber: cint): culong =
  XWhitePixel(dpy, screenNumber)

proc DefaultDepth*(dpy: PDisplay, screenNumber: cint): cint =
  XDefaultDepth(dpy, screenNumber)

proc BitmapUnit*(dpy: PDisplay): cint =
  XBitmapUnit(dpy)

proc ScreenCount*(dpy: PDisplay): cint =
  XScreenCount(dpy)

proc ScreenOfDisplay*(dpy: PDisplay, screenNumber: cint): PScreen =
  XScreenOfDisplay(dpy, screenNumber)

proc RootWindow*(dpy: PDisplay, screenNumber: cint): Window =
  XRootWindow(dpy, screenNumber)
