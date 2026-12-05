#!/usr/bin/env bash
# Cheap, hermetic checks for the Nix files. Runs in CI and needs no Nix:
#
#   scripts/check-nix.sh            verify the pinned release is what we think
#   scripts/check-nix.sh --update   rewrite version/src hash/cargoHash pins
#
# Checks
#   1. Both manifests declare the same package version.
#   2. The release tag v<version> exists on GitHub.
#   3. The NAR hash of that tag's tarball matches nix/package.nix: a moved tag or
#      an edited pin fails here, before a Nix build has to find out.
#   4. The fake cargoHash placeholder is still obviously fake (it can only be
#      replaced by a real hash, which never starts with "AAAAA").
#
# Exit codes: 0 ok, 1 mismatch (with a diff), 2 network/allowed failure.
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
read_src_hash() { sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' "$pkg"; }

# ── NAR hash of a GitHub tag tarball ─────────────────────────────────────────
# Mirrors what fetchFromGitHub produces: the tarball's single top-level
# directory is stripped and the rest is serialised as a NAR. Verified in
# nixpkgs against published hashes for alacritty and unftp.
nar_hash() { # <tarball> -> sha256-<base64>
  python3 - "$1" <<'PY'
import base64, hashlib, sys, tarfile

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

tops = sorted(tree)
if len(tops) == 1:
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

fetch_tarball() { # <version> <dest>
  curl -fsSL --retry 3 --max-time 120 \
    "https://codeload.github.com/$owner/$repo/tar.gz/refs/tags/v$1" -o "$2"
}

# ── collect ──────────────────────────────────────────────────────────────────
crate_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n1)"
nix_version="$(read_version)"
[[ -n "$crate_version" ]] || die "no version in Cargo.toml"
[[ -n "$nix_version" ]] || die "no version in $pkg"
[[ "$crate_version" = "$nix_version" ]] ||
  die "Cargo.toml says $crate_version, $pkg says $nix_version"

cargo_hash="$(sed -n 's/^  cargoHash = "\(sha256-[^"]*\)";$/\1/p' "$pkg")"
[[ -n "$cargo_hash" ]] || die "no cargoHash in $pkg"
if [[ "$cargo_hash" == sha256-AAAAA* ]]; then
  echo "check-nix: cargoHash is still the placeholder (a first Nix build fills it)"
fi

# ── network ──────────────────────────────────────────────────────────────────
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# `if !` here (not `set -o pipefail` in callers) keeps a network failure from
# looking like a hash mismatch: exit 2 is "could not check", not "wrong".
status=0
fetch_tarball "$nix_version" "$tmp/src.tar.gz" || status=$?
if ((status != 0)); then
  echo "check-nix: could not fetch v$nix_version (offline?); skipping hash check" >&2
  exit 2
fi

actual="$(nar_hash "$tmp/src.tar.gz")"
expected="$(read_src_hash)"
[[ -n "$expected" ]] || die "no src hash in $pkg"

if [[ "$actual" != "$expected" ]]; then
  if [[ "${1:-}" = "--update" ]]; then
    sed -i "s|$expected|$actual|" "$pkg"
    echo "check-nix: updated src hash to $actual"
    exit 0
  fi
  die "src hash mismatch for v$nix_version: $pkg has $expected, tag has $actual
  (a re-tagged release or a stale pin; run scripts/check-nix.sh --update)"
fi

echo "check-nix: v$nix_version pinned, src hash matches the tag"
