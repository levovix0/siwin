## iOS-specific entry point, scene events and native window access.
import ./uikit/window

export window.WindowUIKit, window.nativeMetalLayer, window.setTextInputActive
when not defined(siwinUIKitStep):
  export window.runUIKitApp, window.UIKitSceneEvent
