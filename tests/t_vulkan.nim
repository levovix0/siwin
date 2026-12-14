import unittest

const UseVulkan = defined(linux) or defined(bsd) or defined(feature.siwin.vulkan)

when UseVulkan:
  import std/sequtils
  import siwin, vmath
  import ./vulkan_setup

  proc renderVulkanFrame() =
    var ticks, frames: int
    let exts = getRequiredVulkanExtensions()
    let cexts = exts.mapit(cstring(it))
    instance = createInstance(cexts)

    let globals = newSiwinGlobals()

    let window = globals.newVulkanWindow(
      cast[pointer](instance),
      title = "Vulkan test",
      size = ivec2(WIDTH.int32, HEIGHT.int32),
      resizable = false,
    )
    surface = cast[typeof(surface)](window.vulkanSurface)

    init()
    run window,
      WindowEventsHandler(
        onRender: proc(e: RenderEvent) =
          tick()
          inc frames
        ,
        onKey: proc(e: KeyEvent) =
          if e.pressed and e.key == Key.escape:
            close e.window
        ,
        onTick: proc(e: TickEvent) =
          inc ticks
          if ticks > 180:
            close e.window
        ,
      )
    deinit()
    check frames > 0

test "Vulkan":
  when UseVulkan:
    if isVulkanAvailable():
      renderVulkanFrame()
    else:
      skip()
  else:
    skip()
