# UIKit window tests

Run from the Siwin root on an Apple Silicon Mac with Xcode, an iOS
Simulator runtime and the OpenGL example dependency installed. Boot a
disposable iPhone simulator first. The test writes to its clipboard.
Use its UDID in place of `booted` if several simulators are running.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export SDKROOT=$(xcrun --sdk iphonesimulator --show-sdk-path)
app=build/Siwin.app
mkdir -p "$app"
cp tests/ios/Info.plist "$app/"

testWindow() {
  nim c --os:ios --cpu:arm64 --cc:clang \
    --passC:"-target arm64-apple-ios15.0-simulator" \
    --passL:"-target arm64-apple-ios15.0-simulator" \
    --out:"$app/Siwin" "$@" tests/t_uikit_window.nim &&
  codesign --force --sign - "$app" &&
  xcrun simctl install booted "$app" &&
  xcrun simctl launch --console booted org.siwin.WindowTest |
    grep 'UIKit window passed'
}

testWindow
testWindow --noMain -d:siwinUIKitStep
```

The first run uses Metal and the main-thread scene callbacks. The second
checks OpenGL ES rendering, context switching and the `firstStep`/`step`
loop. Both verify clipboard access, callback thread, initial size, requested
redraws and close delivery.
