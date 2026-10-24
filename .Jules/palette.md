## 2024-05-24 - Accessibility for visually hidden controls
**Learning:** SwiftUI controls like Toggle and Stepper require descriptive strings for their labels to ensure VoiceOver accessibility, even when they are visually hidden using `.labelsHidden()`. Empty strings ("") make them inaccessible. Also icon-only buttons need `.accessibilityLabel()` and `.help()`.
**Action:** Always provide meaningful string labels to `Toggle`, `Stepper`, and add `.accessibilityLabel` to icon-only buttons, relying on `.labelsHidden()` to control visual presentation instead of using empty strings.
