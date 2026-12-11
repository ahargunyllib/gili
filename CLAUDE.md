# Gili: agent notes

- **PRODUCT.md is the spec.** Read it before changing anything. If code and PRODUCT.md disagree, ask before diverging.
- **Follow its widget architecture.** Each feature is one widget in its own folder, registered with one line in `WidgetRegistry.swift`. Data lives in `@Observable` services, not views. Pops go through `Island`, never the window.
- **Respect the non-goals and milestone order.** Build M0 (the shell) first, then M1, M2, and so on. Build only the simple, normal path; log edge cases in the backlog.
- **Build from scratch.** Never fork another notch app and never add a notch/island UI library. Other projects are references only.
- **Stack:** Swift 6 (strict concurrency), SwiftUI + AppKit. No dependencies unless writing it yourself clearly costs more.
- **Other apps' data is read-only.** Never write to the T3 cache or Claude Code's Keychain token (no refresh, no rewrite).
