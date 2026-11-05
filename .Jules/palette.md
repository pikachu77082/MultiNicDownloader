## 2023-10-27 - SwiftUI Accessibility Enhancements
**Learning:** SwiftUI requires explicitly setting `.accessibilityLabel()` and `.help()` on icon-only buttons for VoiceOver and tooltips, and controls like `Toggle` and `Stepper` need descriptive label strings during initialization even if `.labelsHidden()` is applied, otherwise they lack context in screen readers.
**Action:** Always provide initial descriptive strings to input controls and use `.accessibilityLabel()`/`.help()` for icon-only buttons in SwiftUI components.
## 2023-10-27 - VoiceOver Visibility of Visual SwiftUI Shapes
**Learning:** Custom UI representations built with `RoundedRectangle` and `GeometryReader` are ignored by VoiceOver, even when tooltips (`.help()`) are provided for mouse users.
**Action:** explicitly apply `.accessibilityElement(children: .ignore)`, `.accessibilityLabel()`, and `.accessibilityValue()` to ensure that custom shape-based visual widgets are properly exposed to screen reader users.
