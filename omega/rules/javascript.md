---
paths: ["**/*.js", "**/*.mjs", "**/*.ts", "**/package.json"]
---
# JavaScript / TypeScript (match the project's runtime and WebView/browser target)
- No `.skip`/`xit`/`xdescribe`, `@ts-ignore` or `eslint-disable` added to make a check pass; no empty `catch {}`.
- Every promise is awaited or has a `.catch`; every `$.ajax`/`fetch` handles failure.
- Listeners, timers and subscriptions registered in a component are removed on teardown.
- Node: no sync I/O on the request path, no hardcoded secrets, config read from one validated place.
- User data never goes through `innerHTML`/`.html()`/`v-html`.
- Do not use syntax newer than the target runtime supports (`?.`, `??`, `#private`): check the version first.
