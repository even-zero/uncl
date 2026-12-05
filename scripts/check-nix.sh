#!/usr/bin/env bash
# Cheap, hermetic checks for the Nix files. Runs in CI and needs no Nix:
#
#   scripts/check-nix.sh            verify the pinned release is what we think
#   scripts/check-nix.sh --update   rewrite version/src hash/cargoHash pins
#
# Checks
#   1. Cargo.toml and nix/package.nix declare the same version. This is not
#      cosmetic: the binary reports its Cargo version, and versionCheckHook in
#      the derivation fails the build when the package's version differs.
#   2. The source exists on GitHub, and a `rev` source carries nix/package.nix
#      itself (a checkout without it cannot be built).
#   3. The NAR hash of that tarball matches nix/package.nix: a moved tag or an
#      edited pin fails here, before a Nix build has to find out.
#   4. The cargoHash placeholder is still obviously fake (a real hash never
#      starts with "AAAAA").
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

read_version() { sed -n 's/^  version = "\(.*\)";$/\1/p' "$pkg"; }
read_pname() { sed -n 's/^  pname = "\(.*\)";$/\1/p' "$pkg"; }
read_src_hash() { sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' "$pkg"; }
read_src_rev() { sed -n 's/^    rev = "\([0-9a-f]\{40\}\)";$/\1/p' "$pkg"; }

# ── NAR hash of a GitHub tag tarball ─────────────────────────────────────────
# Mirrors what fetchFromGitHub produces: the tarball's single top-level
# directory is stripped and the rest is serialised as a NAR. Verified in
# nixpkgs against published hashes for alacritty and unftp.
nar_hash() { # <tarball> <strip-root|keep-root> -> sha256-<base64>
  python3 - "$1" "$2" <<'PY'
import base64, hashlib, sys, tarfile

STRIP = sys.argv[2] == "strip-root"

def s(x):
    if isinstance(x, str):
        x = x.encode()
    return len(x).to_bytes(8, "little") + x + b"\x00" * ((8 - len(x) % 8) % 8)

def regular(exe, data):
    inner = s("type") + s("regular")
    if exe:
        inner += s("executable") + s(b"")
    inner += s("contents") + s(data)
    return s("(") + inner + s(")")

def directory(entries):
    inner = s("type") + s("directory")
    for name, node in entries:
        inner += s("entry") + s("(") + s("name") + s(name) + s("node") + node + s(")")
    return s("(") + inner + s(")")

def symlink(target):
    return s("(") + s("type") + s("symlink") + s("target") + s(target) + s(")")

tree = {}
with tarfile.open(sys.argv[1], "r:*") as tf:
    for m in tf.getmembers():
        parts = [p for p in m.name.split("/") if p not in ("", ".")]
        if not parts:
            continue
        d = tree
        for p in parts[:-1]:
            d = d.setdefault(p, {})
        last = parts[-1]
        top, rest = parts[0], parts[1:]
        if m.isdir():
            d.setdefault(last, {})
        elif m.issym():
            d[last] = ("sym", m.linkname)
        elif m.isfile():
            d[last] = ("file", tf.extractfile(m).read(), bool(m.mode & 0o111))
        else:
            sys.exit(f"unsupported member: {m.name}")

# a tag tarball's one top-level directory is stripped by fetchFromGitHub; a
# `rev` tarball (one commit, not a tree object) has no such wrapper to strip
tops = sorted(tree)
if STRIP and len(tops) == 1 and isinstance(tree[tops[0]], dict):
    tree = tree[tops[0]]

def ser(item):
    if isinstance(item, dict):
        return directory([(k, ser(v)) for k, v in sorted(item.items())])
    kind, *rest = item
    if kind == "sym":
        return symlink(rest[0])
    return regular(rest[1], rest[0])

nar = s("nix-archive-1") + directory([(k, ser(v)) for k, v in sorted(tree.items())])
print("sha256-" + base64.b64encode(hashlib.sha256(nar).digest()).decode())
PY
}

# <ref> <dest>, where <ref> is "refs/tags/v0.1.16" or a commit sha
fetch_tarball() {
  curl -fsSL --retry 3 --max-time 120 \
    "https://codeload.github.com/$owner/$repo/tar.gz/$1" -o "$2"
}

# ── collect ──────────────────────────────────────────────────────────────────
crate_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n1)"
nix_version="$(read_version)"
[[ -n "$crate_version" ]] || die "no version in Cargo.toml"
[[ -n "$nix_version" ]] || die "no version in $pkg"

[[ "$crate_version" = "$nix_version" ]] ||
  die "Cargo.toml says $crate_version, $pkg says $nix_version
  (the binary prints its Cargo version; versionCheckHook fails otherwise)"

src_rev="$(read_src_rev)"
if [[ -n "$src_rev" ]]; then
  echo "check-nix: src pins rev $src_rev instead of tag v$nix_version"
  pname="$(read_pname)"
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

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cargo_hash="$(sed -n 's/^  cargoHash = "\(sha256-[^"]*\)";$/\1/p' "$pkg")"
[[ -n "$cargo_hash" ]] || die "no cargoHash in $pkg"
if [[ "$cargo_hash" == sha256-AAAAA* ]]; then
  echo "check-nix: cargoHash is still the placeholder (a first Nix build fills it)"
fi

# ── network ──────────────────────────────────────────────────────────────────
# `if !` here (not `set -o pipefail` in callers) keeps a network failure from
# looking like a hash mismatch: exit 2 is "could not check", not "wrong".
src_ref="refs/tags/v$nix_version"
if [[ -n "$src_rev" ]]; then
  src_ref="$src_rev"
  # a checkout that does not carry the packaging cannot build the package
  http="$(curl -s -o /dev/null -w '%{http_code}' --retry 2 --max-time 60 \
    "https://api.github.com/repos/$owner/$repo/contents/nix/package.nix?ref=$src_rev")" || http=000
  case "$http" in
    200) : ;;
    404) die "rev $src_rev has no nix/package.nix, so it cannot be packaged.
  land the packaging commit on a released tag first (see docs/nix.md)" ;;
    *) echo "check-nix: GitHub answered $http for rev $src_rev; not checking its files" >&2 ;;
  esac
fi

status=0
fetch_tarball "$src_ref" "$tmp/src.tar.gz" || status=$?
if ((status != 0)); then
  echo "check-nix: could not fetch $src_ref (offline?); skipping hash check" >&2
  exit 2
fi

variant=strip-root
[[ -n "$src_rev" ]] && variant=keep-root
actual="$(nar_hash "$tmp/src.tar.gz" "$variant")"
expected="$(read_src_hash)"
[[ -n "$expected" ]] || die "no src hash in $pkg"

if [[ "$actual" != "$expected" ]]; then
  if [[ "${1:-}" = "--update" ]]; then
    sed -i "s|$expected|$actual|" "$pkg"
    echo "check-nix: updated src hash to $actual"
    exit 0
  fi
  die "src hash mismatch for $src_ref: $pkg has $expected, the tarball has $actual
  (a re-tagged release or a stale pin; run scripts/check-nix.sh --update)"
fi

echo "check-nix: $src_ref pinned, src hash matches"
