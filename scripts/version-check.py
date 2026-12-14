#!/usr/bin/env python3
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SEMVER = re.compile(
    r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"
)
SYSPRIMS_COMPAT = re.compile(r"^0\.6\.(0|[1-9]\d*)$")
CRATES_IO_SOURCE = "registry+https://github.com/rust-lang/crates.io-index"


def fail(message: str) -> None:
    print(f"error: {message}", file=sys.stderr)
    raise SystemExit(1)


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def check_exact_registry_req(spec: object, crate: str, expected: str) -> None:
    if isinstance(spec, str):
        if spec != expected:
            fail(f"{crate} requirement is {spec!r}, expected {expected!r}")
        return
    if isinstance(spec, dict):
        if "git" in spec or "path" in spec or "registry" in spec:
            fail(f"{crate} dependency must come from crates.io without git/path/registry overrides")
        if spec.get("version") != expected:
            fail(f"{crate} requirement is {spec.get('version')!r}, expected {expected!r}")
        return
    fail(f"missing or invalid {crate} dependency specification")


def iter_dep_tables(manifest: dict) -> list[dict]:
    tables: list[dict] = []
    for key in ("dependencies", "dev-dependencies", "build-dependencies"):
        table = manifest.get(key)
        if isinstance(table, dict):
            tables.append(table)
    targets = manifest.get("target")
    if isinstance(targets, dict):
        for target_cfg in targets.values():
            if not isinstance(target_cfg, dict):
                continue
            for key in ("dependencies", "dev-dependencies", "build-dependencies"):
                table = target_cfg.get(key)
                if isinstance(table, dict):
                    tables.append(table)
    return tables


version_file = read("VERSION")
if not version_file.endswith("\n") or version_file.count("\n") != 1:
    fail("VERSION must contain exactly one SemVer followed by LF")

version = version_file.strip()
if not SEMVER.fullmatch(version):
    fail(f"VERSION is not SemVer: {version}")

cargo_text = read("Cargo.toml")
try:
    manifest = tomllib.loads(cargo_text)
except tomllib.TOMLDecodeError as exc:
    fail(f"Cargo.toml is not valid TOML: {exc}")

package = manifest.get("package")
if not isinstance(package, dict):
    fail("Cargo.toml [package] table not found")

pkg_version = package.get("version")
if pkg_version != version:
    fail(f"Cargo.toml version {pkg_version!r} does not match VERSION {version!r}")

if package.get("publish") is not True:
    fail("Cargo.toml package.publish must be true")

deps = manifest.get("dependencies")
if not isinstance(deps, dict) or "sysprims-timeout" not in deps:
    fail("missing sysprims-timeout registry dependency")
check_exact_registry_req(deps["sysprims-timeout"], "sysprims-timeout", "0.6.0")

unix_deps = (
    manifest.get("target", {})
    .get("cfg(unix)", {})
    .get("dependencies", {})
)
if not isinstance(unix_deps, dict) or "sysprims-session" not in unix_deps:
    fail("missing cfg(unix) sysprims-session registry dependency")
check_exact_registry_req(unix_deps["sysprims-session"], "sysprims-session", "0.6.0")

for table in iter_dep_tables(manifest):
    for dep_name, dep_spec in table.items():
        if isinstance(dep_spec, dict) and "git" in dep_spec:
            fail(f"Cargo.toml must not contain git dependency: {dep_name}")

include_list = package.get("include", [])
if any("Cargo.toml.orig" in str(entry) for entry in include_list):
    fail("Cargo.toml must not reference Cargo.toml.orig")
if (ROOT / "Cargo.toml.orig").exists():
    fail("Cargo.toml.orig must not exist")

for path in ("CHANGELOG.md", "RELEASE_NOTES.md", f"docs/releases/v{version}.md"):
    if not (ROOT / path).is_file():
        fail(f"missing release document: {path}")

lock_text = read("Cargo.lock")
try:
    lock = tomllib.loads(lock_text)
except tomllib.TOMLDecodeError as exc:
    fail(f"Cargo.lock is not valid TOML: {exc}")

packages = lock.get("package")
if not isinstance(packages, list):
    fail("Cargo.lock missing [[package]] entries")

for pkg in packages:
    if not isinstance(pkg, dict):
        continue
    src = str(pkg.get("source", ""))
    if src.startswith("git+https://github.com/3leaps/sysprims"):
        fail(f"Cargo.lock still contains git-sourced sysprims package: {pkg.get('name')}")

for crate in ("sysprims-session", "sysprims-timeout"):
    matches = [pkg for pkg in packages if isinstance(pkg, dict) and pkg.get("name") == crate]
    if not matches:
        fail(f"Cargo.lock missing registry source for {crate}")
    for pkg in matches:
        if pkg.get("source") != CRATES_IO_SOURCE:
            fail(f"Cargo.lock has non-crates.io source for {crate}: {pkg.get('source')!r}")
        pkg_ver = str(pkg.get("version", ""))
        if not SYSPRIMS_COMPAT.fullmatch(pkg_ver):
            fail(f"Cargo.lock has {crate} {pkg_ver}, expected stable 0.6.x")

print(f"[ok] version pack is coherent for v{version}")
