## UIKit and QuartzCore selectors missing from darwin.
import pkg/darwin/objc/runtime
import pkg/darwin/core_graphics/cggeometry
import pkg/darwin/foundation/[nsautoreleasepool, nsrunloop, nsset, nsstring]
import pkg/darwin/ui_kit/[uiview, uiwindow, uiwindowscene]
export
  runtime, nsautoreleasepool, nsrunloop, nsset, nsstring, uiview, uiwindow,
  uiwindowscene

{.passL: "-framework UIKit -framework QuartzCore -framework Metal -lobjc".}

type
  UIViewController* = ptr object of NSObject
  UISceneConfiguration* = ptr object of NSObject
  UISceneSession* = ptr object of NSObject
  UITraitCollection* = ptr object of NSObject
  CADisplayLink* = ptr object of NSObject
  UITouch* = ptr object of NSObject
  UIPress* = ptr object of NSObject
  UIKey* = ptr object of NSObject
  UIEvent* = ptr object of NSObject

proc UIApplicationMain*(
  argc: cint, argv: cstringArray, principalClass, delegateClass: NSString
): cint {.importc, cdecl.}

proc role*(session: UISceneSession): NSString {.objc.}
proc configuration*(
  cls: typedesc[UISceneConfiguration], name, role: NSString
): UISceneConfiguration {.objc: "configurationWithName:sessionRole:".}

proc setDelegateClass*(
  config: UISceneConfiguration, cls: ObjcClass
) {.objc: "setDelegateClass:".}

proc initWithScene*(
  window: UIWindow, scene: UIWindowScene
): UIWindow {.objc: "initWithWindowScene:".}

proc setRootViewController*(
  window: UIWindow, controller: UIViewController
) {.objc: "setRootViewController:".}

proc rootViewController*(window: UIWindow): UIViewController {.objc.}
proc makeKeyAndVisible*(window: UIWindow) {.objc.}
proc setView*(controller: UIViewController, view: UIView) {.objc: "setView:".}
proc view*(controller: UIViewController): UIView {.objc.}
proc becomeFirstResponder*(responder: NSObject): bool {.objc.}
proc isFirstResponder*(view: UIView): bool {.objc.}
proc initWithFrame*(view: UIView, frame: CGRect): UIView {.objc: "initWithFrame:".}
proc bounds*(view: UIView): CGRect {.objc.}
proc bounds*(window: UIWindow): CGRect {.objc.}
proc setMultipleTouchEnabled*(
  view: UIView, enabled: bool
) {.objc: "setMultipleTouchEnabled:".}

proc setOpaque*(view: UIView, opaque: bool) {.objc: "setOpaque:".}
proc setNeedsLayout*(view: UIView) {.objc.}
proc layoutIfNeeded*(view: UIView) {.objc.}
proc traitCollection*(view: UIView): UITraitCollection {.objc.}
proc displayScale*(traits: UITraitCollection): CGFloat {.objc.}
proc contentScaleFactor*(view: UIView): CGFloat {.objc.}
proc setContentScaleFactor*(
  view: UIView, scale: CGFloat
) {.objc: "setContentScaleFactor:".}

proc locationInView*(touch: UITouch, view: UIView): CGPoint {.objc: "locationInView:".}
proc key*(press: UIPress): UIKey {.objc.}
proc keyCode*(key: UIKey): NSInteger {.objc.}
proc modifierFlags*(key: UIKey): NSUInteger {.objc.}
proc modifierFlags*(event: UIEvent): NSUInteger {.objc.}

var NSRunLoopCommonModes* {.importc.}: NSRunLoopMode
proc displayLink*(
  cls: typedesc[CADisplayLink], target: NSObject, action: SEL
): CADisplayLink {.objc: "displayLinkWithTarget:selector:".}

proc setPaused*(link: CADisplayLink, paused: bool) {.objc: "setPaused:".}
proc addToRunLoop*(
  link: CADisplayLink, loop: NSRunLoop, mode: NSRunLoopMode
) {.objc: "addToRunLoop:forMode:".}

proc invalidate*(link: CADisplayLink) {.objc.}
