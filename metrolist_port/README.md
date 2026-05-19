# Metrolist iOS Port

This folder is the new iOS/Kotlin Multiplatform port. The Android app in
`../metrolist_source` remains the reference implementation.

Phase 0 goals:

- Build a Kotlin Multiplatform `shared` module for iOS.
- Build a native SwiftUI `iosApp`.
- Link the SwiftUI app to the generated `Shared` Kotlin framework.
- Keep reusable logic in `shared` and iOS platform behavior in `iosApp`.

Useful checks:

```bash
cd metrolist_port
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
./gradlew :shared:iosSimulatorArm64Test :shared:linkDebugFrameworkIosSimulatorArm64
```

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project metrolist_port/iosApp/Metrolist.xcodeproj \
  -scheme Metrolist \
  -destination 'platform=iOS Simulator,name=iPhone 17e,OS=26.5' \
  build
```
