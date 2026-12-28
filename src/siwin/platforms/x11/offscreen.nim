import pkg/[vmath]
import ../../[siwindefs]
import ../any/window as anyWindow
import ./[glx, siwinGlobals, window]
import ./x11api
import ./x11api as x

static: discard XSyncCounter 0  # so ./window is considered used (it is needed for siwin_x11_dispatch_window_event definition)

type
  InvisibleOpenglWindowX11* = ref InvisibleOpenglWindowX11Obj
  InvisibleOpenglWindowX11Obj = object of anyWindow.Window
    globals: SiwinGlobalsX11
    handle: x.Window
    ctx: GlxContext


proc `=destroy`(window: InvisibleOpenglWindowX11Obj) {.siwin_destructor.} =
  if window.handle != 0:
    discard window.globals.display.XDestroyWindow(window.handle)

proc newOpenglContextX11*(globals: SiwinGlobalsX11): InvisibleOpenglWindowX11 =
  new result
  result.globals = globals
  let root = globals.display.DefaultRootWindow

  var vi: XVisualInfo
  discard globals.display.XMatchVisualInfo(globals.display.DefaultScreen, 24, TrueColor, vi.addr)
  let cmap = globals.display.XCreateColormap(root, vi.visual, AllocNone)
  var swa = XSetWindowAttributes(colormap: cmap)
  result.handle = globals.display.XCreateWindow(root, 0, 0, 1, 1, 0, vi.depth, InputOutput, vi.visual, CwColormap or CwEventMask or CwBorderPixel or CwBackPixel, swa.addr)

  result.ctx = globals.display.newGlxContext(vi.addr)
  globals.display.makeCurrent(result.handle, result.ctx)

method `size=`*(window: InvisibleOpenglWindowX11, v: IVec2) =
  window.m_size = v


method makeCurrent*(window: InvisibleOpenglWindowX11) =
  window.globals.display.makeCurrent(window.handle, window.ctx)
