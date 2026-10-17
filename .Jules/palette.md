## 2024-10-17 - SwiftUI Empty Strings and VoiceOver
**Learning:** In SwiftUI, VoiceOver completely ignores controls like `Toggle` and `Stepper` if their string initializations are empty (`""`), even when visually hidden with `.labelsHidden()`.
**Action:** Always provide descriptive strings when initializing these controls so they are accessible to screen readers, then apply `.labelsHidden()` to keep them visually out of the way.
