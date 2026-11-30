# Bugstack Swift SDK

Reports your server-side Swift application's errors to
[Bugstack](https://bugstack.ai), which finds the cause in your repository and
opens a pull request with the fix.

```swift
.package(url: "https://github.com/Bugstackai/bugstack-sdk-swift.git", from: "1.0.0")
```

- `Bugstack`: the core, Foundation only.
- `BugstackVapor`: a Vapor 4 middleware that reports every request that fails
  with a 5xx, with the route template that matched (`/api/orders/:id`).

Swift 5.10 or later, on Linux and macOS. Set `BUGSTACK_API_KEY` in the
environment.

## Vapor

```swift
import Bugstack
import BugstackVapor

public func configure(_ app: Application) throws {
    Bugstack.start(.vapor)
    app.middleware.use(BugstackMiddleware())
    try routes(app)
}
```

Vapor's own `ErrorMiddleware` comes first in the chain, so this runs inside it:
a thrown error passes through on its way to being answered. An `AbortError`
with a status under 500 (a 404, a validation 400) is not reported. If you
replace the error middleware with your own, add `BugstackMiddleware` after it.

A Swift error carries no stack trace, so the route is what tells Bugstack where
the request was handled; give your errors a description (`LocalizedError`) and
the report names what went wrong.

## Anywhere

```swift
import Bugstack

Bugstack.start()   // or Bugstack.start(options)

do {
    try importOrders(file)
} catch {
    Bugstack.capture(error)
    throw error
}

Bugstack.capture(BugstackEvent(kind: "CarrierTimeout", message: "no answer in 30 s"))
```

| `BugstackOptions` | Default | |
|---|---|---|
| `apiKey` | `BUGSTACK_API_KEY` | Without a key nothing is sent and the app runs as before. |
| `environment` | `BUGSTACK_ENVIRONMENT`, else `production` | |
| `release` | `BUGSTACK_RELEASE` | The deployed version, e.g. a git SHA. |
| `endpoint` | `BUGSTACK_ENDPOINT`, else Bugstack's | |
| `beforeSend` | nil | Change an event, or return nil to drop it. |
| `debug` | `false` | Log what is sent, and why anything is dropped, to stderr. |

`Bugstack.flush(timeout:)` waits for queued errors to send.

## How it sends

Each event carries the error's type, its description, and the route, method and
status, POSTed in order from one serial queue with your key in the
`X-BugStack-API-Key` header. A 5xx, a 429 or a network error is retried twice; a
4xx is not. The same error is sent once a minute. Nothing it does throws into
your application. A crash (a trap, a force-unwrapped nil) ends the process before
any in-process SDK can report it.

## License

Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
