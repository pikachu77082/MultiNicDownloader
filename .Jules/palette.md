## 2026-10-23 - Descriptive Hidden Labels for Accessibility
**Learning:** Even when controls like `Toggle` and `Stepper` are visually hidden using `.labelsHidden()`, their text parameters are read by VoiceOver.
**Action:** Initialize SwiftUI controls with descriptive text (e.g., `Toggle("Use \(interface.displayName)")`) instead of empty strings, even if they are meant to be visually hidden, to ensure they remain accessible to screen readers.
