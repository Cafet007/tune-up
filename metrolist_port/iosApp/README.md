# Metrolist iOS App

Native SwiftUI shell for the iOS port.

Open `Metrolist.xcodeproj` in Xcode. The app target runs a build phase named
`Build Shared KMP Framework`, which builds and embeds the Kotlin Multiplatform
`Shared` framework before Swift compilation.

For iPhone installs, use the same signing team that worked in `../test_app`.
