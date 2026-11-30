# Changelog

## 1.0.0

First release.

- `Bugstack`: `Bugstack.start`, `capture(_ error:request:)`, `capture(_ event:)`,
  `flush(timeout:)`; `BugstackEvent(error:)` (the error's type and its
  `LocalizedError` description) and `BugstackEvent(kind:message:)`;
  `beforeSend`; dedup of the same error for a minute; a bounded queue; retries
  on 5xx, 429 and network errors. Foundation only.
- `BugstackVapor`: `BugstackMiddleware` reports a request that fails with a 5xx,
  with the route template Vapor matched; an `AbortError` under 500 is not
  reported.

Replaces the unreleased 0.1.0 work, which is kept in this repository's history.
