#!/usr/bin/env bash
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
VERSION="$(tr -d '\r\n' < "$ROOT/VERSION")"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/sysprims-pty-release-tooling.XXXXXX")"
GPG_TMP_ROOT="$(mktemp -d "/tmp/sysprims-pty-gpg.XXXXXX")"
cleanup() {
	if [ -n "${GPG_TMP_ROOT:-}" ] && [ -d "$GPG_TMP_ROOT" ]; then
		for gpghome in "$GPG_TMP_ROOT"/t "$GPG_TMP_ROOT"/u; do
			if [ -d "$gpghome" ]; then
				gpgconf --homedir "$gpghome" --kill all >/dev/null 2>&1 || true
			fi
		done
		rm -rf "$GPG_TMP_ROOT"
	fi
	if [ -n "${TMP_ROOT:-}" ] && [ -d "$TMP_ROOT" ]; then
		rm -rf "$TMP_ROOT"
	fi
}
trap cleanup EXIT HUP INT TERM

expect_fail() {
	label="$1"
	shift
	if "$@" >/dev/null 2>&1; then
		echo "error: expected failure did not occur: $label" >&2
		exit 1
	fi
	echo "[ok] negative control failed as expected: $label"
}

copy_root="$TMP_ROOT/repo"
mkdir -p "$copy_root"
tar -C "$ROOT" \
	--exclude .git \
	--exclude target \
	--exclude dist \
	--exclude __pycache__ \
	-cf - . | tar -C "$copy_root" -xf -

git -C "$copy_root" init -q
git -C "$copy_root" add .
git -C "$copy_root" \
	-c user.name="release tooling test" \
	-c user.email="release-tooling-test@example.invalid" \
	commit -q -m "test fixture"

stub_bin="$TMP_ROOT/stub-bin"
mkdir -p "$stub_bin"
cat > "$stub_bin/minisign" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$stub_bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [ "$1" = "run" ] && [ "$2" = "list" ]; then
	case "${GH_STUB_MODE:-}" in
		workflow-success)
			printf '[{"databaseId":1,"headBranch":"%s","headSha":"%s","status":"completed","conclusion":"success","url":"https://example.invalid/run"}]\n' "$GH_STUB_TAG" "$GH_STUB_SHA"
			;;
		workflow-pending)
			printf '[{"databaseId":1,"headBranch":"%s","headSha":"%s","status":"in_progress","conclusion":"","url":"https://example.invalid/run"}]\n' "$GH_STUB_TAG" "$GH_STUB_SHA"
			;;
		*)
			printf '[]\n'
			;;
	esac
	exit 0
fi

if [ "$1" = "release" ] && [ "$2" = "view" ]; then
	if printf '%s\n' "$*" | grep -Fq ".isDraft"; then
		case "${GH_STUB_MODE:-}" in
			release-nondraft) printf 'false\n' ;;
			*) printf 'true\n' ;;
		esac
		exit 0
	fi
	if printf '%s\n' "$*" | grep -Fq ".assets[].name"; then
		case "${GH_STUB_MODE:-}" in
			release-unsigned-good)
				printf '%s\n' LICENSE-MIT "release-notes-${GH_STUB_TAG}.md" "sbom-${GH_STUB_VERSION}.cdx.json"
				;;
			release-unsigned-missing)
				printf '%s\n' LICENSE-MIT "release-notes-${GH_STUB_TAG}.md"
				;;
			release-signed-good)
				printf '%s\n' \
					LICENSE-MIT \
					"release-notes-${GH_STUB_TAG}.md" \
					"sbom-${GH_STUB_VERSION}.cdx.json" \
					SHA256SUMS \
					SHA256SUMS.minisig \
					SHA512SUMS \
					SHA512SUMS.minisig \
					sysprims-pty-minisign.pub
				;;
			release-signed-unexpected)
				printf '%s\n' \
					LICENSE-MIT \
					"release-notes-${GH_STUB_TAG}.md" \
					"sbom-${GH_STUB_VERSION}.cdx.json" \
					SHA256SUMS \
					SHA256SUMS.minisig \
					SHA512SUMS \
					SHA512SUMS.minisig \
					sysprims-pty-minisign.pub \
					stale-extra.zip
				;;
			*)
				printf '\n'
				;;
		esac
		exit 0
	fi
fi

if [ "$1" = "release" ] && { [ "$2" = "upload" ] || [ "$2" = "edit" ]; }; then
	printf '%s\n' "$*" >> "${GH_STUB_MUTATION_LOG:?}"
	exit 0
fi

echo "unexpected gh stub call: $*" >&2
exit 1
EOF
chmod +x "$stub_bin/minisign" "$stub_bin/gh"

expect_fail "SYSPRIMS_PTY_REQUIRE_TAG requires an annotated tag" \
	env SYSPRIMS_PTY_REQUIRE_TAG=1 "$copy_root/scripts/release-guard-tag-version.sh"

# Ephemeral GPG keys for signed-tag positive and negative controls
gpg_trusted="$GPG_TMP_ROOT/t"
gpg_untrusted="$GPG_TMP_ROOT/u"
mkdir -m 700 "$gpg_trusted" "$gpg_untrusted"
GNUPGHOME="$gpg_trusted" gpg --batch --pinentry-mode loopback --passphrase "" --quick-generate-key "Release Tooling Trusted <trusted@example.invalid>" ed25519 cert never >/dev/null 2>&1
trusted_primary="$(GNUPGHOME="$gpg_trusted" gpg --batch --with-colons --list-keys | awk -F: '$1=="fpr" {print $10; exit}')"
GNUPGHOME="$gpg_trusted" gpg --batch --pinentry-mode loopback --passphrase "" --quick-add-key "$trusted_primary" ed25519 sign never >/dev/null 2>&1
trusted_subkey="$(GNUPGHOME="$gpg_trusted" gpg --batch --with-colons --list-keys | awk -F: '$1=="sub"{s=1; next} s && $1=="fpr"{print $10; exit}')"

GNUPGHOME="$gpg_untrusted" gpg --batch --pinentry-mode loopback --passphrase "" --quick-generate-key "Release Tooling Untrusted <untrusted@example.invalid>" ed25519 sign never >/dev/null 2>&1
untrusted_primary="$(GNUPGHOME="$gpg_untrusted" gpg --batch --with-colons --list-keys | awk -F: '$1=="fpr" {print $10; exit}')"

mkdir -p "$copy_root/docs/security"
GNUPGHOME="$gpg_trusted" gpg --batch --armor --export "$trusted_primary" > "$copy_root/docs/security/release-signing-keys.asc"
printf 'primary=%s\nsubkey=%s\n' "$trusted_primary" "$trusted_subkey" > "$copy_root/docs/security/expected-tag-fingerprints.txt"
git -C "$copy_root" add docs/security/release-signing-keys.asc docs/security/expected-tag-fingerprints.txt
git -C "$copy_root" \
	-c user.name="release tooling test" \
	-c user.email="release-tooling-test@example.invalid" \
	commit -q -m "commit fixture signing key"

git -C "$copy_root" \
	-c user.name="release tooling test" \
	-c user.email="release-tooling-test@example.invalid" \
	tag -a "v${VERSION}" -m "v${VERSION}"
expect_fail "post-tag guard rejects unsigned annotated tag" \
	env SYSPRIMS_PTY_REQUIRE_TAG=1 "$copy_root/scripts/release-guard-tag-version.sh"
git -C "$copy_root" tag -d "v${VERSION}" >/dev/null

GNUPGHOME="$gpg_untrusted" git -C "$copy_root" \
	-c user.name="release tooling test" \
	-c user.email="release-tooling-test@example.invalid" \
	-c gpg.program=gpg \
	tag -s "v${VERSION}" -u "$untrusted_primary" -m "v${VERSION}"
expect_fail "post-tag guard rejects tag signed by untrusted key" \
	env SYSPRIMS_PTY_REQUIRE_TAG=1 "$copy_root/scripts/release-guard-tag-version.sh"
git -C "$copy_root" tag -d "v${VERSION}" >/dev/null

GNUPGHOME="$gpg_trusted" git -C "$copy_root" \
	-c user.name="release tooling test" \
	-c user.email="release-tooling-test@example.invalid" \
	-c gpg.program=gpg \
	tag -s "v${VERSION}" -u "${trusted_subkey}!" -m "v${VERSION}"
SYSPRIMS_PTY_REQUIRE_TAG=1 "$copy_root/scripts/release-guard-tag-version.sh" >/dev/null
echo "[ok] post-tag guard accepts tag signed by committed signing subkey"

for crate in sysprims-session sysprims-timeout; do
	for bad_ver in 0.7.1-rc.1 0.6.0; do
		bad_copy="$TMP_ROOT/bad-lock-${crate}-${bad_ver}"
		mkdir -p "$bad_copy"
		tar -C "$copy_root" --exclude .git -cf - . | tar -C "$bad_copy" -xf -
		python3 -c '
import re, sys
from pathlib import Path
lock = Path(sys.argv[1])
crate = sys.argv[2]
bad_ver = sys.argv[3]
text = lock.read_text(encoding="utf-8")
updated, count = re.subn(
    rf"(?s)(\[\[package\]\]\nname = \"{re.escape(crate)}\"\nversion = \")([^\"]+)(\")",
    rf"\g<1>{bad_ver}\g<3>",
    text,
    count=1,
)
assert count == 1, f"expected 1 match for {crate}, got {count}"
lock.write_text(updated, encoding="utf-8")
' "$bad_copy/Cargo.lock" "$crate" "$bad_ver"
		expect_fail "version-check rejects ${bad_ver} lock version for ${crate}" \
			python3 "$bad_copy/scripts/version-check.py"
	done
done

copy_sha="$(git -C "$copy_root" rev-parse "refs/tags/v${VERSION}^{commit}")"
expect_fail "tag workflow verifier requires completed success on exact tag commit" \
	env PATH="$stub_bin:$PATH" \
		GH_STUB_MODE=workflow-pending \
		GH_STUB_TAG="v${VERSION}" \
		GH_STUB_SHA="$copy_sha" \
		"$copy_root/scripts/verify-tag-release-workflow.sh" "v${VERSION}"
env PATH="$stub_bin:$PATH" \
	GH_STUB_MODE=workflow-success \
	GH_STUB_TAG="v${VERSION}" \
	GH_STUB_SHA="$copy_sha" \
	"$copy_root/scripts/verify-tag-release-workflow.sh" "v${VERSION}" >/dev/null
echo "[ok] tag workflow verifier accepts completed success on exact tag commit"

asset_dir="$TMP_ROOT/assets"
mkdir -p "$asset_dir"
printf 'license\n' > "$asset_dir/LICENSE-MIT"
printf 'notes\n' > "$asset_dir/release-notes-v${VERSION}.md"
printf 'stale\n' > "$asset_dir/release-notes-v0.8.0.md"
printf '{}\n' > "$asset_dir/sbom-${VERSION}.cdx.json"
expect_fail "checksum generation rejects stale versioned assets" \
	"$ROOT/scripts/generate-checksums.sh" "v${VERSION}" "$asset_dir"

empty_dir="$TMP_ROOT/empty-keys"
mkdir -p "$empty_dir"
expect_fail "public key verification requires minisign public key" \
	"$ROOT/scripts/verify-public-keys.sh" "$empty_dir"

expect_fail "unsigned draft inventory rejects missing assets" \
	env PATH="$stub_bin:$PATH" \
		GH_STUB_MODE=release-unsigned-missing \
		GH_STUB_TAG="v${VERSION}" \
		GH_STUB_VERSION="$VERSION" \
		"$ROOT/scripts/verify-release-draft-assets.sh" "v${VERSION}" unsigned
env PATH="$stub_bin:$PATH" \
	GH_STUB_MODE=release-unsigned-good \
	GH_STUB_TAG="v${VERSION}" \
	GH_STUB_VERSION="$VERSION" \
	"$ROOT/scripts/verify-release-draft-assets.sh" "v${VERSION}" unsigned >/dev/null
echo "[ok] unsigned draft inventory accepts exact assets"

expect_fail "signed draft inventory rejects unexpected assets" \
	env PATH="$stub_bin:$PATH" \
		GH_STUB_MODE=release-signed-unexpected \
		GH_STUB_TAG="v${VERSION}" \
		GH_STUB_VERSION="$VERSION" \
		"$ROOT/scripts/verify-release-draft-assets.sh" "v${VERSION}" signed

pgp_dir="$TMP_ROOT/partial-pgp"
mkdir -p "$pgp_dir"
printf 'x  y\n' > "$pgp_dir/SHA256SUMS"
printf 'x  y\n' > "$pgp_dir/SHA512SUMS"
printf 'dummy\n' > "$pgp_dir/SHA256SUMS.minisig"
printf 'dummy\n' > "$pgp_dir/SHA512SUMS.minisig"
printf '%s\n' 'untrusted comment: fake public key for negative test' > "$pgp_dir/sysprims-pty-minisign.pub"
printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' '-----END PGP PUBLIC KEY BLOCK-----' \
	> "$pgp_dir/sysprims-pty-release-signing-key.asc"
expect_fail "signature verification requires complete PGP signature set" \
	env PATH="$stub_bin:$PATH" "$ROOT/scripts/verify-signatures.sh" "$pgp_dir"

upload_dir="$TMP_ROOT/upload"
mkdir -p "$upload_dir"
for file in SHA256SUMS SHA256SUMS.minisig SHA512SUMS SHA512SUMS.minisig sysprims-pty-minisign.pub "release-notes-v${VERSION}.md"; do
	printf 'dummy\n' > "$upload_dir/$file"
done
mutation_log="$TMP_ROOT/gh-mutations.log"
expect_fail "upload refuses non-draft release before mutation" \
	env PATH="$stub_bin:$PATH" \
		GH_STUB_MODE=release-nondraft \
		GH_STUB_MUTATION_LOG="$mutation_log" \
		"$ROOT/scripts/upload-release-assets.sh" "v${VERSION}" "$upload_dir"
if [ -e "$mutation_log" ]; then
	echo "error: non-draft upload attempted release mutation" >&2
	exit 1
fi
echo "[ok] non-draft upload exits before release mutation"

echo "[ok] release tooling negative controls passed"
