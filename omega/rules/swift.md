---
paths: ["**/*.swift"]
---
# Swift + SwiftUI (match the project's minimum target)
- Value types for data; JSON through explicit `Codable` structs, no `[String: Any]`/`JSONSerialization`.
- Never create a `Task` in a view `body`; use `.task`/`.task(id:)`. A cancelled or stale result must not overwrite newer state.
- UI-bound types are `@MainActor`; no `DispatchQueue.main`/`asyncAfter` for UI; no `DispatchSemaphore.wait()` in async code; never hold a lock across `await`.
- `[weak self]` only for stored or long-lived closures (observers, timers, delegates), not in short `Task {}`.
- No value-less `.animation(_:)`; `Button` for actions, not `.onTapGesture`; stable model IDs, never array offsets.
- No `DateFormatter()`/`NumberFormatter()` created in `body`; money is `Decimal`, formatted with `FormatStyle`.
- Tests: no `sleep` to wait for async work (use `confirmation` or an awaited expectation); no shared mutable state between tests.
