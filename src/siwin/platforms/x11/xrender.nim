import ./x11api
import ../../siwindefs

siwin_loadDynlibIfExists libXrenderHandle:
  proc XRenderFindVisualFormat*(dpy: PDisplay, visual: PVisual): PXRenderPictFormat {.raises: [].}

proc xrenderAvailable*(): bool =
  libXrenderHandle != nil and XRenderFindVisualFormat != nil
