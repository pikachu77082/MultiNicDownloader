## 2023-10-27 - SwiftUI Accessibility Enhancements
**Learning:** SwiftUI requires explicitly setting `.accessibilityLabel()` and `.help()` on icon-only buttons for VoiceOver and tooltips, and controls like `Toggle` and `Stepper` need descriptive label strings during initialization even if `.labelsHidden()` is applied, otherwise they lack context in screen readers.
**Action:** Always provide initial descriptive strings to input controls and use `.accessibilityLabel()`/`.help()` for icon-only buttons in SwiftUI components.

## 2023-11-06 - SwiftUI Custom Layout Accessibility
**Learning:** Custom SwiftUI controls built with layout primitives like `GeometryReader` and `ZStack` are invisible to screen readers by default.
**Action:** Always apply `.accessibilityElement(children: .ignore)`, `.accessibilityLabel()`, and `.accessibilityValue()` to these layout-based components to ensure proper VoiceOver support and provide context to visually impaired users.
