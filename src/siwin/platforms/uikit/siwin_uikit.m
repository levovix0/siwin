#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>

extern int siwinUIKitConnect(void *view, void *layer);
extern void siwinUIKitDisconnect(void);
extern void siwinUIKitSize(int width, int height, float scale);
// Match UIKitSceneEvent in window.nim.
enum SiwinSceneEvent {
  SiwinWillEnterForeground,
  SiwinDidBecomeActive,
  SiwinWillResignActive,
  SiwinDidEnterBackground
};
extern void siwinUIKitSceneEvent(int event);
extern void siwinUIKitFrame(void);
extern void siwinUIKitTouch(uintptr_t key, int phase, float x, float y);

extern void siwinUIKitKey(int usage, int keyFlags, int eventFlags,
                          int pressed, int cancelled, int editing);
extern void siwinUIKitText(const char *text);
extern int siwinUIKitHasText(void);

static void sendKeys(NSSet<UIPress *> *presses, UIPressesEvent *event,
                     BOOL down, BOOL cancelled, BOOL editing) {
  int eventFlags = event ? (int)event.modifierFlags : -1;
  for (UIPress *press in presses) {
    UIKey *key = press.key;
    if (!key) continue;
    siwinUIKitKey((int)key.keyCode, (int)key.modifierFlags, eventFlags,
                  down, cancelled, editing);
  }
}

@interface SiwinMetalView : UIView <UIKeyInput>
@end

@implementation SiwinMetalView
+ (Class)layerClass { return CAMetalLayer.class; }

- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)hasText { return siwinUIKitHasText(); }
- (void)insertText:(NSString *)text { siwinUIKitText(text.UTF8String); }
- (void)deleteBackward { siwinUIKitText("\b"); }
- (UITextAutocorrectionType)autocorrectionType { return UITextAutocorrectionTypeNo; }
- (UITextAutocapitalizationType)autocapitalizationType {
  return UITextAutocapitalizationTypeNone;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  // A CAMetalLayer-backed view can start at 1x even on a Retina display.
  CGFloat scale = self.traitCollection.displayScale;
  if (scale <= 0) scale = self.contentScaleFactor;
  if (self.contentScaleFactor != scale) self.contentScaleFactor = scale;
  CGSize size = self.bounds.size;
  siwinUIKitSize(lround(size.width * scale), lround(size.height * scale), scale);
}

- (void)sendTouches:(NSSet<UITouch *> *)touches phase:(int)phase {
  for (UITouch *touch in touches) {
    CGPoint p = [touch locationInView:self];
    siwinUIKitTouch((uintptr_t)(__bridge void *)touch, phase, p.x, p.y);
  }
}

// Match TouchPhase in input.nim. UIKit also has stationary and region phases.
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
  [self sendTouches:touches phase:0];
}
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
  [self sendTouches:touches phase:1];
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
  [self sendTouches:touches phase:2];
}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
  [self sendTouches:touches phase:3];
}
@end

@interface SiwinViewController : UIViewController
@end

@implementation SiwinViewController
- (BOOL)canBecomeFirstResponder { return YES; }

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  sendKeys(presses, event, YES, NO, self.view.isFirstResponder);
  [super pressesBegan:presses withEvent:event];
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  sendKeys(presses, event, NO, NO, self.view.isFirstResponder);
  [super pressesEnded:presses withEvent:event];
}

- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  sendKeys(presses, event, NO, YES, self.view.isFirstResponder);
  [super pressesCancelled:presses withEvent:event];
}
@end

@interface SiwinSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) CADisplayLink *displayLink;
@end

@implementation SiwinSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  SiwinViewController *controller = [SiwinViewController new];
  SiwinMetalView *view = [[SiwinMetalView alloc] initWithFrame:self.window.bounds];
  view.multipleTouchEnabled = YES;
  controller.view = view;
  self.window.rootViewController = controller;
  [self.window makeKeyAndVisible];
  [controller becomeFirstResponder];
  [view setNeedsLayout];
  [view layoutIfNeeded];
  view.opaque = !siwinUIKitConnect((__bridge void *)view, (__bridge void *)view.layer);
  self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
  self.displayLink.paused = YES;
  [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)frame:(CADisplayLink *)link {
  siwinUIKitFrame();
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
  siwinUIKitSceneEvent(SiwinWillEnterForeground);
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
  siwinUIKitSceneEvent(SiwinDidBecomeActive);
  self.displayLink.paused = NO;
}

- (void)sceneWillResignActive:(UIScene *)scene {
  self.displayLink.paused = YES;
  siwinUIKitSceneEvent(SiwinWillResignActive);
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
  siwinUIKitSceneEvent(SiwinDidEnterBackground);
}

- (void)sceneDidDisconnect:(UIScene *)scene {
  [self.displayLink invalidate];
  self.displayLink = nil;
  siwinUIKitDisconnect();
  self.window = nil;
}
@end

@interface SiwinAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation SiwinAppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  UISceneConfiguration *config = [[UISceneConfiguration alloc]
      initWithName:nil sessionRole:session.role];
  config.delegateClass = SiwinSceneDelegate.class;
  return config;
}
@end

int siwinUIKitSetTextInput(void *handle, int enabled) {
  UIView *view = (__bridge UIView *)handle;
  if (view.isFirstResponder == (enabled != 0)) return 1;
  if (enabled) return [view becomeFirstResponder];
  return [view.window.rootViewController becomeFirstResponder];
}

int siwinUIKitMain(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(SiwinAppDelegate.class));
  }
}
