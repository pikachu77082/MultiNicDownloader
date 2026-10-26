## 2026-10-26 - VoiceOver Context in SwiftUI
**Learning:** Empty initializers combined with `.labelsHidden()` break VoiceOver context in SwiftUI. Icon-only buttons also need explicit `.help()` and `.accessibilityLabel()` to provide hover tooltips and screen reader context.
**Action:** Ensure all SwiftUI controls (Toggle, Stepper) are initialized with descriptive strings, even if hidden visually. Add `.help()` and `.accessibilityLabel()` to icon-only buttons.
