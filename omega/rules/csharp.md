---
paths: ["**/*.cs"]
---
# C# (match the project's language version; never use features newer than it)
- No empty `catch {}`; no `#pragma warning disable`/`SuppressMessage` to silence the compiler; no `<NoWarn>` or `TreatWarningsAsErrors=false` added to a csproj.
- No disabled tests (`Skip=`, `[Ignore]`, `#if false`); no `Thread.Sleep`/`Task.Delay` in tests to hide a race: fix the race.
- async/await end to end: no `.Result`/`.Wait()` on a Task or ValueTask, no `Task.Run` around sync I/O; dispose `IDisposable`/`IAsyncDisposable`.
- No multiple enumeration of a deferred `IEnumerable`; no `dynamic` or untyped `Dictionary<string,object>` for JSON (typed classes/records).
- No mutable `struct`; public API returns `IReadOnlyList<T>`/`IEnumerable<T>`, not `List<T>`.
- Zero tests run is not verification, even with exit 0.
