# Pulse iPhone app

Native SwiftUI app for iOS 17+. The YouTube Music engine is JavaScript (`Engine/`); Pulse runs it in a hidden web view and talks to it through a small Swift bridge.

## Build

The normal free path is Codemagic using the repository-root `codemagic.yaml`; it produces an unsigned `Pulse-unsigned.ipa` for SideStore to re-sign on-device.

On a Mac with Xcode and XcodeGen:

```sh
xcodegen generate
open Pulse.xcodeproj
```

The bundle id is `com.youssef.pulse`. Installing a newer build over an old one keeps local data.
