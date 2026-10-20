## 2024-05-24 - Hidden Labels in SwiftUI Need Text
**Learning:** When using `.labelsHidden()` in SwiftUI (e.g., on `Toggle` or `Stepper`), passing an empty string (`""`) causes VoiceOver to announce generic component names without context. Passing a descriptive string (e.g., `Toggle("Enable Wi-Fi")`) provides VoiceOver with the correct context while remaining visually hidden.
**Action:** Always initialize SwiftUI controls with descriptive strings, even if `.labelsHidden()` will be applied later.
