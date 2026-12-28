import std/dynlib
import x11/[x, xlib, xutil]
import ../../siwindefs

export x.Drawable
export xlib except
  Screen, Window, Cursor, Time, XChangeProperty, XCloseDisplay, XCloseIM, XConnectionNumber,
  XConvertSelection, XCreateBitmapFromData, XCreateColormap, XCreateFontCursor, XCreateGC,
  XCreateIC, XCreatePixmap, XCreatePixmapCursor, XCreateSimpleWindow, XCreateWindow, XDefineCursor,
  XDeleteProperty, XDestroyIC, XDestroyWindow, XFlush, XFree, XFreeCursor, XFreeGC, XFreePixmap,
  XGetAtomName, XGetDefault, XGetGeometry, XGetSelectionOwner, XGetWindowProperty, XIconifyWindow,
  XInternAtom, XKeycodeToKeysym, XLookupKeysym, XMapRaised, XMapWindow, XMoveWindow, XNextEvent,
  XOpenDisplay, XOpenIM, XPending, XPutImage, XQueryKeymap, XQueryPointer, XRaiseWindow,
  XResizeWindow, XRootWindow, XSelectInput, XSendEvent, XSetICFocus, XSetSelectionOwner,
  XSetTransientForHint, XSetWMProtocols, XSync, XTranslateCoordinates, XUngrabPointer,
  XUnmapWindow, XUnsetICFocus, XVisualIDFromVisual, XGetWindowAttributes, Xutf8LookupString
export xutil except
  XGetNormalHints, XGetVisualInfo, XMatchVisualInfo, XSetClassHint, XSetNormalHints, XSetWMHints,
  Xutf8SetWMProperties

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
    argv: PPchar,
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
    XSetNormalHints != nil and XSetWMHints != nil and Xutf8SetWMProperties != nil
