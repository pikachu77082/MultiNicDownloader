## 2024-05-24 - Descriptive Initializers and Modifiers for SwiftUI Controls
**Learning:** In SwiftUI, `Toggle` and `Stepper` elements require descriptive string initializers for VoiceOver accessibility, even when visually hidden using `.labelsHidden()`. Additionally, icon-only buttons need `.help()` and `.accessibilityLabel()` modifiers to provide hover tooltips and screen reader context.
**Action:** Always provide meaningful strings to SwiftUI control initializers (avoiding `""`) and append `.help()` and `.accessibilityLabel()` to buttons that lack text labels.
