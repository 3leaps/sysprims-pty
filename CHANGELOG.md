# Changelog

All notable changes to `sysprims-pty` are documented here.

## 0.11.0 - 2026-12-16

- Updates `sysprims-session` and `sysprims-timeout` dependencies to
  SemVer-compatible `0.7.0` requirements (`>=0.7.0, <0.8.0`), adopting the
  published `sysprims` 0.7 line.
- Refreshes `Cargo.lock` (`serial2` `0.2.40` -> `0.2.41` and `sysprims-*`
  `0.6.0` -> `0.7.0`).
- Enforces PGP-signed release tags against the committed release signing key
  in local and CI release verification.
- Breaking minor bump (`0.10.0` -> `0.11.0`) because `sysprims-timeout` types
  appear in the public API (`ContainedPtyGuard`, `ContainmentChild`,
  `TerminateTreeConfig`); downstream consumers that depend on
  `sysprims-timeout` directly must update to `0.7.x`.

## 0.10.0 - 2026-12-14

- Updates `sysprims-session` and `sysprims-timeout` dependencies from exact
  `=0.2.4` pins to SemVer-compatible `0.6.0` requirements (`>=0.6.0, <0.7.0`),
  adopting the published `sysprims` 0.6 line and removing the transitive
  `rsfulmen` / `unsafe-libyaml` dependency chain.
- Refreshes `Cargo.lock` to clear published `serde_json` advisories and yanked
  `serde` / `pin-project-lite` versions.
- Adds `deny.toml` and CI security/license checks (`cargo deny` and
  `cargo audit`), SHA-pins GitHub Actions, and replaces third-party Rust
  toolchain and GitHub release actions with pinned local/CLI equivalents.
- Breaking version bump (`0.9.x` -> `0.10.0`) because `sysprims-timeout` types
  appear in the public API (`ContainedPtyGuard`, `ContainmentChild`,
  `TerminateTreeConfig`).

## 0.9.2 - 2026-09-21

- Updates the exact `sysprims-session` and `sysprims-timeout` pins to the
  published 0.2.4 line.
- Refreshes locked `anyhow` and `event-listener` dependencies to versions
  without published advisories.
- Fixes MSRV clippy findings in the async example and pins the contributor
  toolchain to Rust 1.88.0 so local gates match CI.
- No API or behavior changes.

## 0.9.1 - 2026-09-01

- First public release for the crates.io publication.
- Adds Rustfmt to the tag release workflow package gate so `make check` is
  fully provisioned on Rust 1.88.0.
- Leaves `v0.9.0` as a non-release annotated tag with no GitHub release and no
  crates.io publication.

## 0.9.0 - 2026-09-01

- Initial release-preparation tag. No GitHub release or crates.io publication.
- Configures the `sysprims-pty` crate while retaining the `portable_pty`
  library target for migration compatibility.
- Uses registry-resolvable `sysprims-session` and `sysprims-timeout` 0.2.3
  dependencies.
- Adds release/version/package gates and a draft-only GitHub release workflow.
