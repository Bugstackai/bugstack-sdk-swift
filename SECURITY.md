# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability, please report it responsibly:

**Email:** security@bugstack.ai

Please do **not** open a public GitHub issue for security vulnerabilities.

We will respond within 48 hours.

## Supported Versions

| Version | Supported |
|---------|-----------|
| 1.x     | Yes       |

## Security Design

- The core uses Foundation only; `BugstackVapor` adds Vapor.
- What is sent: the error's type and description, and for a
  request its route template, method and status. Never the URL, headers,
  cookies, the request body, the client's address or any user data.
- `beforeSend` lets you change or drop every event before it leaves your app.
- Without an API key nothing is sent.
- The SDK never throws into your application.
- The default endpoint is HTTPS.
