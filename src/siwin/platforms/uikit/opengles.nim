## OpenGL ES on iOS presents a color renderbuffer backed by a CAEAGLLayer.
## The context and its framebuffer belong to the thread running the app.
import ./bindings
from pkg/darwin/quartz_core/calayer import CALayer

{.passL: "-framework OpenGLES".}

type EAGLContext = ptr object of NSObject

proc initWithApi(
  ctx: EAGLContext, api: NSUInteger
): EAGLContext {.objc: "initWithAPI:".}

proc setCurrentContext(
  cls: typedesc[EAGLContext], ctx: EAGLContext
): bool {.objc: "setCurrentContext:".}

proc currentContext(cls: typedesc[EAGLContext]): EAGLContext {.objc.}
proc storage(
  ctx: EAGLContext, target: cuint, layer: CALayer
): bool {.objc: "renderbufferStorage:fromDrawable:".}

proc presentRenderbuffer(
  ctx: EAGLContext, target: cuint
): bool {.objc: "presentRenderbuffer:".}

{.push importc, cdecl, header: "<OpenGLES/ES3/gl.h>".}
proc glGenFramebuffers(count: cint, ids: ptr cuint)
proc glGenRenderbuffers(count: cint, ids: ptr cuint)
proc glBindFramebuffer(target, id: cuint)
proc glBindRenderbuffer(target, id: cuint)
proc glFramebufferRenderbuffer(target, attachment, kind, id: cuint)
proc glRenderbufferStorage(target, format: cuint, width, height: cint)
proc glCheckFramebufferStatus(target: cuint): cuint
proc glViewport(x, y, width, height: cint)
proc glFinish()
{.pop.}

const
  Framebuffer = 0x8D40'u32
  Renderbuffer = 0x8D41'u32
  ColorAttachment = 0x8CE0'u32
  DepthAttachment = 0x8D00'u32
  DepthComponent16 = 0x81A5'u32
  FramebufferComplete = 0x8CD5'u32

type EaglSurface* = object
  context: EAGLContext
  framebuffer, color, depth: cuint

proc `=destroy`*(surface: EaglSurface) =
  if surface.context != nil:
    {.cast(raises: []).}:
      if surface.context == EAGLContext.currentContext():
        discard EAGLContext.setCurrentContext(nil)
      # This is the only context in its share group. Releasing it frees its buffers.
      surface.context.release()

proc `=wasMoved`*(surface: var EaglSurface) =
  surface.context = nil

proc `=copy`*(dest: var EaglSurface, src: EaglSurface) {.error.}
proc `=dup`*(src: EaglSurface): EaglSurface {.error.}

proc initialized*(surface: EaglSurface): bool {.inline.} =
  surface.context != nil

proc makeCurrent*(surface: EaglSurface) =
  if not EAGLContext.setCurrentContext(surface.context):
    raise newException(ValueError, "Could not activate the OpenGL ES context")
  glBindFramebuffer(Framebuffer, surface.framebuffer)

proc initContext*(surface: var EaglSurface) =
  surface.context = EAGLContext.alloc().initWithApi(3)
  if surface.context == nil:
    surface.context = EAGLContext.alloc().initWithApi(2)
  if surface.context == nil:
    raise newException(ValueError, "Could not create an OpenGL ES context")
  surface.makeCurrent()

proc resize*(surface: var EaglSurface, layer: CALayer, width, height: int32) =
  surface.makeCurrent()
  if surface.framebuffer == 0:
    glGenFramebuffers(1, addr surface.framebuffer)
    glGenRenderbuffers(1, addr surface.color)
    glGenRenderbuffers(1, addr surface.depth)
    glBindFramebuffer(Framebuffer, surface.framebuffer)
  glBindRenderbuffer(Renderbuffer, surface.color)
  if not surface.context.storage(Renderbuffer, layer):
    raise newException(ValueError, "Could not allocate the OpenGL ES drawable")
  glFramebufferRenderbuffer(Framebuffer, ColorAttachment, Renderbuffer, surface.color)
  glBindRenderbuffer(Renderbuffer, surface.depth)
  glRenderbufferStorage(Renderbuffer, DepthComponent16, width, height)
  glFramebufferRenderbuffer(Framebuffer, DepthAttachment, Renderbuffer, surface.depth)
  if glCheckFramebufferStatus(Framebuffer) != FramebufferComplete:
    raise newException(ValueError, "Incomplete OpenGL ES framebuffer")
  glViewport(0, 0, width, height)

proc present*(surface: EaglSurface): bool =
  surface.makeCurrent()
  glBindRenderbuffer(Renderbuffer, surface.color)
  result = surface.context.presentRenderbuffer(Renderbuffer)

proc finish*(surface: EaglSurface) =
  surface.makeCurrent()
  glFinish()
