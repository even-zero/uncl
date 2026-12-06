#!/usr/bin/env bash
# Cheap, hermetic checks for the Nix packaging. Runs in CI and needs no Nix:
#
#   scripts/check-nix.sh              verify the pins in nix/package.nix
#   scripts/check-nix.sh --update-version <v>  move the pins to a new release
#
# What is checked, in the order a mistake bites:
#
#   1. Every `version` in the tree agrees: Cargo.toml, nix/package.nix and the
#      `v<version>` header in readme.md. The binary prints its Cargo version and
#      versionCheckHook fails an install whose `--version` disagrees with the
#      package version, so a drift here is a broken package, not a typo.
#   2. If `src` pins a bare commit (`rev`), that checkout carries
#      nix/package.nix itself — a source without the packaging cannot be built —
#      and the tag it would replace does not already contain the same version.
#   3. The NAR hash of the pinned GitHub tarball equals `src.hash`.
#      scripts/nar-hash.py re-derives the value the way fetchFromGitHub does, so
#      a moved tag, an edited pin or a hand-copied hash fails here, before a Nix
#      build has to find out.
#   4. `cargoHash` is not the placeholder, and — when the `.crate` files are
#      already cached — still matches Cargo.lock.
#   5. If `meta.maintainers` names a handle (the nixpkgs copy does; this file
#      ships `[ ]` so the flake keeps evaluating), that handle exists in
#      nixpkgs' maintainers/maintainer-list.nix. An unregistered handle is an
#      evaluation error, not a warning.
#
# `--update-version <v>` rewrites the three version pins this repository owns
# (Cargo.toml, nix/package.nix and the readme banner) for a release that already
# exists as a tag, then recomputes both Nix hashes: `src.hash` from the tag's
# tarball, `cargoHash` from Cargo.lock via scripts/cargo-deps-hash.py (which
# downloads the .crate files into a cache first).
#
# Exit codes: 0 ok, 1 mismatch, 2 could not check (network).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

pkg="nix/package.nix"
owner="even-zero"
repo="uncl"

die() {
  echo "check-nix: $*" >&2
  exit 1
}
warn() {
  printf 'check-nix: warning: %s\n' "$*" >&2
}

read_version() { sed -n 's/^  version = "\(.*\)";$/\1/p' "$pkg"; }
read_pname() { sed -n 's/^  pname = "\(.*\)";$/\1/p' "$pkg"; }
read_src_hash() { sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' "$pkg"; }
read_src_rev() { sed -n 's/^    rev = "\([0-9a-f]\{40\}\)";$/\1/p' "$pkg"; }
read_cargo_hash() { sed -n 's/^  cargoHash = "\(sha256-[^"]*\)";$/\1/p' "$pkg"; }
read_maintainer() { sed -n 's/^    maintainers = with lib\.maintainers; \[ \([^] ]*\) \];$/\1/p' "$pkg"; }
digest_of() { # sha256-<base64> -> <base64>
  printf '%s' "${1#sha256-}"
}
crate_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n1)"
nix_version="$(read_version)"
readme_version="$(sed -n 's/^v\([0-9][0-9.]*\)$/\1/p' readme.md | head -n1)"
pname="$(read_pname)"
[[ -n "$crate_version" ]] || die "no version in Cargo.toml"
[[ -n "$nix_version" ]] || die "no version in $pkg"
[[ -n "$pname" ]] || die "no pname in $pkg"
[[ "$crate_version" = "$nix_version" ]] ||
  die "Cargo.toml says $crate_version, $pkg says $nix_version
  (the binary prints its Cargo version; versionCheckHook fails otherwise)"
[[ -z "$readme_version" || "$readme_version" = "$nix_version" ]] ||
  die "readme.md banner says v$readme_version, $pkg says $nix_version"

# ── maintainers ───────────────────────────────────────────────────────────────
# The file deliberately ships `maintainers = [ ];`: the flake and the no-flake
# route build against a pinned nixpkgs that does not know the author yet, and
# `lib.maintainers.<handle>` for an unregistered handle is an evaluation error.
# A handle that *is* named must exist in nixpkgs, though, or the package does
# not evaluate — that is what this checks.
maintainer="$(read_maintainer)"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

nixpkgs_rev="$(sed -n 's/^ *"rev": "\([0-9a-f]\{40\}\)",$/\1/p' flake.lock | head -n1)"
if [[ -n "$maintainer" && -n "$nixpkgs_rev" ]]; then
  if curl -fsSL --retry 2 --max-time 60 \
      "https://api.github.com/repos/NixOS/nixpkgs/contents/maintainers/maintainer-list.nix?ref=$nixpkgs_rev" \
      -H 'Accept: application/vnd.github.raw' \
      -o "$tmp/maintainer-list.nix" 2>/dev/null; then
    if ! grep -qE "^  $maintainer = \{" "$tmp/maintainer-list.nix"; then
      die "meta.maintainers names '$maintainer', which is not in nixpkgs'
  maintainers/maintainer-list.nix at $nixpkgs_rev. The package would not
  evaluate. The nixpkgs PR adds the entry first (scripts/prepare-nixpkgs-pr.sh);
  after it merges, the handle exists and the copy in nixpkgs can name it."
    fi
  fi
fi

# ── pin a commit only when no tag can carry this version ────────────────────
src_rev="$(read_src_rev)"
if [[ -n "$src_rev" ]]; then
  echo "check-nix: src pins rev $src_rev instead of tag v$nix_version"
  if ! curl -sSfL --retry 2 --max-time 60 \
      "https://raw.githubusercontent.com/$owner/$repo/v$nix_version/Cargo.toml" \
      -o "$tmp/tag-Cargo.toml" 2>/dev/null; then
    echo "check-nix: could not read the Cargo.toml at v$nix_version; skipping that check" >&2
  else
    tag_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' "$tmp/tag-Cargo.toml" | head -n1)"
    tag_name="$(sed -n 's/^name = "\(.*\)"$/\1/p' "$tmp/tag-Cargo.toml" | head -n1)"
    if [[ "$tag_version" = "$nix_version" && "$tag_name" = "$pname" ]]; then
      die "v$nix_version already carries $pname $nix_version; pin the tag, not a rev"
    fi
  fi
fi

cargo_hash="$(read_cargo_hash)"
[[ -n "$cargo_hash" ]] || die "no cargoHash in $pkg"
if [[ "$cargo_hash" == sha256-AAAAA* ]]; then
  echo "check-nix: cargoHash is still the placeholder (a first Nix build fills it)"
else
  # The pinned cargoHash is the same digest scripts/cargo-deps-hash.py prints.
  # Only recompute it when the crate tarballs are already cached: checking a pin
  # must never download 80 crates.
  if [[ -d "${XDG_CACHE_HOME:-$HOME/.cache}/uncl-crates/tarballs" ]]; then
    if actual_cargo="$(python3 scripts/cargo-deps-hash.py Cargo.lock 2>/dev/null)" &&
       [[ "$(digest_of "$actual_cargo")" != "$(digest_of "$cargo_hash")" ]]; then
      die "cargoHash is stale for this Cargo.lock: $pkg has $cargo_hash, the lockfile gives $actual_cargo
  (a dependency change; scripts/check-nix.sh --update-version <version> rewrites it)"
    fi
  fi
fi

# ── what the pinned source is ────────────────────────────────────────────────
# A tag archive is what a released package pins; a bare commit is the stopgap.
src_ref="refs/tags/v$nix_version"
[[ -n "$src_rev" ]] && src_ref="$src_rev"

# ── --update-version: write the pins this repository owns ───────────────────
fetch_tarball() { # <ref> <dest>
  curl -fsSL --retry 3 --max-time 300 \
    "https://codeload.github.com/$owner/$repo/tar.gz/$1" -o "$2"
}

update_version() { # <new version>
  local new="$1" tarball src_hash cargo_hash
  [[ "$new" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--update-version wants X.Y.Z, not '$new'"
  echo "check-nix: moving the pins to v$new"
  sed -i -E "0,/^version = \"[^\"]*\"\$/s//version = \"$new\"/" Cargo.toml
  sed -i -E "s|^  version = \"[^\"]*\";\$|  version = \"$new\";|" "$pkg"
  sed -i -E "s|^v[0-9]+\.[0-9]+\.[0-9]+\$|v$new|" readme.md

  tarball="$tmp/src.tar.gz"
  fetch_tarball "refs/tags/v$new" "$tarball" ||
    die "could not fetch v$new (does the tag exist?)"
  src_hash="$(python3 scripts/nar-hash.py "$tarball")"
  sed -i -E "s|^    hash = \"sha256-[^\"]*\";\$|    hash = \"$src_hash\";|" "$pkg"
  echo "check-nix: src.hash = $src_hash"

  # cargoHash over the crate sources in the new Cargo.lock. Needs the .crate
  # tarballs (their bytes are part of the hash); the details are in
  # scripts/cargo-deps-hash.py. `cargo vendor` cannot stand in for it: it
  # unpacks, and the fetcher's staging tree is an archive of the tarballs.
  cargo_hash="$(python3 scripts/cargo-deps-hash.py Cargo.lock)"
  sed -i -E "s|^  cargoHash = \"sha256-[^\"]*\";\$|  cargoHash = \"$cargo_hash\";|" "$pkg"
  echo "check-nix: cargoHash = $cargo_hash"
  echo "check-nix: pins are ready; a real nix build is the only proof that nix agrees"
  exit 0
}

if [[ "${1:-}" = "--update-version" ]]; then
  update_version "${2:?--update-version needs X.Y.Z}"
fi

# ── network ──────────────────────────────────────────────────────────────────
# Exit 2 is "could not check" (offline), not "wrong": CI reports it as a warning.
if [[ -n "$src_rev" ]]; then
  # a checkout without the packaging cannot build the package
  http="$(curl -s -o /dev/null -w '%{http_code}' --retry 2 --max-time 60 \
    "https://api.github.com/repos/$owner/$repo/contents/nix/package.nix?ref=$src_rev")" || http=000
  case "$http" in
    200) : ;;
    404) die "rev $src_rev has no nix/package.nix, so it cannot be packaged.
  land the packaging commit on a released tag first (see docs/nix.md)" ;;
    *) echo "check-nix: GitHub answered $http for rev $src_rev; not checking its files" >&2 ;;
  esac
fi

fetch_tarball "$src_ref" "$tmp/src.tar.gz" || {
  echo "check-nix: could not fetch $src_ref (offline?); skipping hash check" >&2
  exit 2
}

actual="$(python3 scripts/nar-hash.py "$tmp/src.tar.gz")"
expected="$(read_src_hash)"
[[ -n "$expected" ]] || die "no src hash in $pkg"
if [[ "$actual" != "$expected" ]]; then
  die "src hash mismatch for $src_ref: $pkg has $expected, the tarball has $actual
  (a re-tagged release or a stale pin; re-derive with scripts/nar-hash.py and update the pin)"
fi

echo "check-nix: $src_ref pinned, src hash matches, versions agree on $nix_version"
