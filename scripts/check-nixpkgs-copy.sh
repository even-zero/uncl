#!/usr/bin/env bash
# Prove that the nixpkgs pull request this repository produces is exactly
# `nix/package.nix` plus a registered maintainer — no drift, no extras.
#
#   scripts/check-nixpkgs-copy.sh [--dir <nixpkgs checkout>]
#                                 [--maintainer <handle>] [--fork <user>]
#
# It clones (or reuses) a shallow, sparse nixpkgs checkout — `maintainers/` and
# `pkgs/by-name/un/` only — runs scripts/prepare-nixpkgs-pr.sh against it, and
# then checks the thing a reviewer would otherwise have to eyeball:
#
#   1. the branch is two commits, in nixpkgs' order: the maintainer entry, then
#      the package
#   2. pkgs/by-name/un/uncl/package.nix equals nix/package.nix once the
#      `maintainers = …` line and the comment above it are set aside (that line
#      is the one deliberate difference; everything else must match the copy
#      the flake builds, which this repository's CI has already built)
#   3. the version in the nixpkgs copy is Cargo.toml's version
#   4. maintainer-list.nix gained the handle exactly once, and the commit that
#      touched it is the first one
#
# Needs git, curl and python3 (the same tools prepare-nixpkgs-pr.sh needs).
# Exit codes: 0 ok, 1 mismatch, 2 could not check (network).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

fork="surajsharma"
maintainer="surajsharma"
dir="$(mktemp -d)/nixpkgs"

while (($# > 0)); do
  case "$1" in
    --dir) dir="${2:?--dir needs a path}"; shift 2 ;;
    --maintainer) maintainer="${2:?--maintainer needs a handle}"; shift 2 ;;
    --fork) fork="${2:?--fork needs a GitHub user}"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

die() {
  echo "check-nixpkgs-copy: $*" >&2
  exit 1
}

if [[ ! -d "$dir/.git" ]]; then
  # Sparse on purpose: a full nixpkgs checkout is a few hundred megabytes, this
  # needs two directories out of it.
  git clone -q --depth=1 --filter=blob:none --sparse \
    https://github.com/NixOS/nixpkgs "$dir" || exit 2
  git -C "$dir" sparse-checkout set maintainers pkgs/by-name/un >/dev/null || exit 2
fi

bash scripts/prepare-nixpkgs-pr.sh --fork "$fork" --maintainer "$maintainer" \
  --dir "$dir" >/dev/null || exit 1

# ── 1. the two commits, in order ─────────────────────────────────────────────
mapfile -t subjects < <(git -C "$dir" log --format=%s upstream/master..uncl |
  tac)
[[ "${#subjects[@]}" = 2 ]] ||
  die "expected two commits on branch uncl, found ${#subjects[@]}: ${subjects[*]}"
[[ "${subjects[0]}" = "maintainers: add $maintainer" ]] ||
  die "first commit is '${subjects[0]}', not 'maintainers: add $maintainer'"

pkg_rel="pkgs/by-name/un/uncl/package.nix"
version="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n1)"
[[ "${subjects[1]}" = "uncl: init at $version" ]] ||
  die "second commit is '${subjects[1]}', not 'uncl: init at $version'"
[[ -f "$dir/$pkg_rel" ]] || die "$pkg_rel is missing from branch uncl"

# ── 2/3. the copy is the repository file plus the maintainer line ────────────
python3 - "$root/nix/package.nix" "$dir/$pkg_rel" "$maintainer" "$version" <<'PY'
import re, sys

repo_path, np_path, handle, version = sys.argv[1:5]
repo, np = open(repo_path).read(), open(np_path).read()

# The maintainer line, with the comment block explaining why the repository
# copy leaves it empty, is the one difference the prep script is allowed to
# make. Blank both sides out and everything else has to be identical.
comment_block = r"(?:[ ]*#[^\n]*\n)*"
repo_norm = re.sub(comment_block + r"[ ]*maintainers = \[ \];\n", "", repo)
np_norm = re.sub(
    comment_block + r"[ ]*maintainers = with lib\.maintainers; \[ [^\]]* \];\n",
    "", np)
if repo_norm != np_norm:
    import difflib
    diff = "".join(difflib.unified_diff(
        repo_norm.splitlines(True), np_norm.splitlines(True),
        "nix/package.nix", f"nixpkgs/{np_path}"))
    sys.exit("the nixpkgs copy differs from nix/package.nix in more than "
             "meta.maintainers:\n" + diff)

if not re.search(r"^    maintainers = with lib\.maintainers; \[ " + handle + r" \];$",
                 np, re.M):
    sys.exit(f"meta.maintainers in the nixpkgs copy does not name {handle}")

pinned = re.search(r'^  version = "(.*)";$', np, re.M)
if not pinned or pinned.group(1) != version:
    sys.exit(f"the nixpkgs copy says {pinned and pinned.group(1)}, "
             f"Cargo.toml says {version}")
print(f"package copy matches nix/package.nix (bar the maintainer line), "
      f"version {version}")
PY

# ── 4. the maintainer entry, exactly once, in the first commit ───────────────
list="maintainers/maintainer-list.nix"
count="$(git -C "$dir" show "uncl:$list" | grep -cE "^  $maintainer = \{" || true)"
[[ "$count" = 1 ]] ||
  die "$list on branch uncl has $count entries for $maintainer, expected 1"
if ! git -C "$dir" show --name-only --format= "$(git -C "$dir" rev-parse uncl~1)" |
  grep -qx "$list"; then
  die "the first commit does not touch $list"
fi
if git -C "$dir" show --name-only --format= uncl | grep -qx "$list"; then
  die "the package commit also touches $list; nixpkgs wants them separate"
fi

echo "check-nixpkgs-copy: branch uncl is ready in $dir"
git -C "$dir" log --format='  %s' upstream/master..uncl
