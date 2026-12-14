#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${SYSPRIMS_PTY_REPO_ROOT:-$(git -C "$SCRIPT_DIR/.." rev-parse --show-toplevel)}"
MODE="${SYSPRIMS_PTY_TAG_GUARD_MODE:-${MODE:-pre-tag}}"
if [ "${SYSPRIMS_PTY_REQUIRE_TAG:-0}" = "1" ]; then
	MODE="post-tag"
fi

cd "$PROJECT_ROOT"

fail() {
	echo "error: $*" >&2
	exit 1
}

verify_signed_tag() {
	local ref="$1"
	local expected_tag="$2"
	local tag_commit="$3"

	command -v gpg >/dev/null 2>&1 ||
		fail "gpg is required to verify signed release tag ${expected_tag}"

	[ "$(git cat-file tag "$ref" | sed -n 's/^tag //p' | head -n 1)" = "$expected_tag" ] ||
		fail "tag object ${expected_tag} names a different tag"

	(
		set -euo pipefail
		local keyring key_asc fp_file primary subkey key_count
		keyring="$(mktemp -d "/tmp/sysprims-pty-tag.XXXXXX")"
		trap 'gpgconf --homedir "$keyring/home" --kill all >/dev/null 2>&1 || true; rm -rf "$keyring"' EXIT HUP INT TERM
		chmod 700 "$keyring"
		mkdir -m 700 "$keyring/home"

		key_asc="$keyring/release-signing-keys.asc"
		fp_file="$keyring/expected-tag-fingerprints.txt"

		[ "$(git ls-tree "$tag_commit" -- docs/security/release-signing-keys.asc | awk '{print $1}')" = "100644" ] ||
			fail "committed docs/security/release-signing-keys.asc is required in ${tag_commit}"
		git cat-file blob "${tag_commit}:docs/security/release-signing-keys.asc" > "$key_asc"
		[ -s "$key_asc" ] ||
			fail "committed docs/security/release-signing-keys.asc is empty"

		if grep -q "PRIVATE KEY BLOCK" "$key_asc"; then
			fail "committed docs/security/release-signing-keys.asc must not contain private key material"
		fi

		[ "$(git ls-tree "$tag_commit" -- docs/security/expected-tag-fingerprints.txt | awk '{print $1}')" = "100644" ] ||
			fail "committed docs/security/expected-tag-fingerprints.txt is required in ${tag_commit}"
		git cat-file blob "${tag_commit}:docs/security/expected-tag-fingerprints.txt" > "$fp_file"
		[ -s "$fp_file" ] ||
			fail "committed docs/security/expected-tag-fingerprints.txt is empty"

		primary="$(awk -F= '$1=="primary" {print $2; exit}' "$fp_file" | tr -d '\r\n')"
		subkey="$(awk -F= '$1=="subkey" {print $2; exit}' "$fp_file" | tr -d '\r\n')"
		[[ "$primary" =~ ^[0-9A-F]{40}$ ]] ||
			fail "committed primary fingerprint is malformed"
		[[ "$subkey" =~ ^[0-9A-F]{40}$ ]] ||
			fail "committed signing subkey fingerprint is malformed"

		GNUPGHOME="$keyring/home" gpg --batch --quiet --import "$key_asc" ||
			fail "failed to import committed release signing key"
		key_count="$(GNUPGHOME="$keyring/home" gpg --batch --with-colons --list-keys | awk -F: '$1=="pub" {n++} END {print n+0}')"
		[ "$key_count" = "1" ] ||
			fail "committed release signing key must hold exactly one primary key (found ${key_count})"

		if ! GNUPGHOME="$keyring/home" git -c gpg.program=gpg verify-tag --raw "$ref" > "$keyring/status" 2>&1; then
			awk '$1=="[GNUPG:]" {print "signature status:", $2}' "$keyring/status" >&2
			fail "tag ${expected_tag} is not validly signed by the committed release key"
		fi

		awk -v primary="$primary" -v permitted="$subkey" '
			$1=="[GNUPG:]" && $2=="VALIDSIG" {valid++; sig_subkey=$3; signer_primary=$NF}
			$1=="[GNUPG:]" && $2=="GOODSIG" {good++}
			$1=="[GNUPG:]" && ($2=="EXPKEYSIG" || $2=="EXPSIG" || $2=="REVKEYSIG" || $2=="KEYREVOKED" || $2=="BADSIG" || $2=="ERRSIG") {bad++}
			END {
				if (bad || good != 1 || valid != 1 || signer_primary != primary || sig_subkey != permitted) {
					exit 1
				}
			}
		' "$keyring/status" ||
			fail "tag ${expected_tag} is not signed by expected subkey ${subkey} of primary ${primary}"
	)
}

python3 scripts/version-check.py

VERSION="$(tr -d '\r\n' < VERSION)"
EXPECTED_TAG="v${VERSION}"
INTENDED_TAG="${SYSPRIMS_PTY_RELEASE_TAG:-$EXPECTED_TAG}"

[ "$INTENDED_TAG" = "$EXPECTED_TAG" ] ||
	fail "intended release tag ${INTENDED_TAG} does not equal ${EXPECTED_TAG}"

case "$MODE" in
pre-tag)
	if [ -n "$(git status --porcelain)" ]; then
		git status --short >&2
		fail "pre-tag guard requires a clean working tree"
	fi
	echo "[ok] pre-tag guard: clean coherent pack intends ${EXPECTED_TAG}"
	;;
post-tag)
	REF="refs/tags/${EXPECTED_TAG}"
	git show-ref --verify --quiet "$REF" ||
		fail "exact tag ${EXPECTED_TAG} does not exist"
	[ "$(git cat-file -t "$REF")" = "tag" ] ||
		fail "tag ${EXPECTED_TAG} must be annotated"
	HEAD_COMMIT="$(git rev-parse 'HEAD^{commit}')"
	TAG_COMMIT="$(git rev-parse "${REF}^{commit}")"
	[ "$TAG_COMMIT" = "$HEAD_COMMIT" ] ||
		fail "tag ${EXPECTED_TAG} peels to ${TAG_COMMIT}, not HEAD ${HEAD_COMMIT}"
	verify_signed_tag "$REF" "$EXPECTED_TAG" "$TAG_COMMIT"
	echo "[ok] post-tag guard: ${EXPECTED_TAG} is signed, annotated, and points at HEAD ${HEAD_COMMIT}"
	;;
*)
	fail "unknown tag guard mode ${MODE}; expected pre-tag or post-tag"
	;;
esac
