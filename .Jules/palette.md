## 2024-06-25 - Hidden Labels Accessibility
**Learning:** SwiftUI components like `Toggle` and `Stepper` that use `.labelsHidden()` to hide their text labels visually still present those labels to VoiceOver users. Passing empty strings (`""`) to these components causes them to lack meaningful accessibility labels, creating a poor experience for screen reader users.
**Action:** Always provide descriptive string labels to `Toggle`, `Stepper`, and similar controls, even if `.labelsHidden()` is applied. The label will serve as the VoiceOver text.
