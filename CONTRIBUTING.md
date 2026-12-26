# Contributing

1. Start with [the server and client contract](docs/api.md) and the affected SDK's README.
2. Use native language conventions. Keep transport, authentication and error handling inside the library. Preserve cancellation, request IDs and unknown response fields where supported.
3. Keep server operations separate from browser and mobile entry points. Never include real credentials, tracking IDs, raw referrers or customer data in a fixture, issue or pull request.
4. Add tests for success and failure. For API changes, update the public specification, fixtures, platform guides and supported clients together.
5. Run `sh check.sh contract` and the relevant [language checks](docs/testing.md) before proposing changes. Describe any compatibility or migration implications.

For a bug report, include the SDK version, runtime and OS, a minimal example with synthetic values, the operation, HTTP status and error code. Report sensitive security issues privately through the contact options on [Shortify](https://shortify.com). Never post keys or private links.

See [releases](docs/releases.md) for versioning and package distribution.
