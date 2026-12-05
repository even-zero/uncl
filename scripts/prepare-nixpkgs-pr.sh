#!/usr/bin/env bash
# Assemble the nixpkgs pull request for uncl from the files in this repository.
#
#   scripts/prepare-nixpkgs-pr.sh --fork <your-github-user> [--dir ../nixpkgs]
#                                 [--maintainer surajsharma]
#
# The nixpkgs package is nix/package.nix, byte for byte, built from the release
# tag whose version it declares. It ships with `maintainers = [ ];` — the
# maintainer commit is only made when that line names the handle, because an
# entry nobody references is rejected by nixpkgs-vet. Add the handle in
# nix/package.nix first (with the author's GitHub id, 5298624 for surajsharma),
# then run this. Nothing is pushed for you.
#
# It clones (or reuses) your nixpkgs fork at ../nixpkgs, syncs it with upstream
# master, copies nix/package.nix to pkgs/by-name/un/uncl/package.nix, optionally
# registers you in maintainers/maintainer-list.nix (only if the package's meta
# names you), commits exactly the changes a PR should contain, and prints the
# push + PR commands. Nothing is pushed for you.
#
# Re-running is safe: with no upstream changes and nothing to sync, it says so.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fork=""
dir="$root/../nixpkgs"
maintainer=""

while (($# > 0)); do
  case "$1" in
    --fork) fork="${2:?--fork needs a GitHub user}"; shift 2 ;;
    --dir) dir="${2:?--dir needs a path}"; shift 2 ;;
    --maintainer) maintainer="${2:?--maintainer needs a handle}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$fork" ]] || { echo "missing --fork <your-github-user>" >&2; exit 1; }

pkg_src="$root/nix/package.nix"
pkg_dst_dir="$dir/pkgs/by-name/un/uncl"
pkg_version="$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$pkg_src")"
pkg_hash="$(sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' "$pkg_src")"
[[ -n "$pkg_version" && -n "$pkg_hash" ]] || { echo "cannot read nix/package.nix" >&2; exit 1; }

if [[ -e "$dir" && ! -d "$dir/.git" ]]; then
  echo "$dir exists but is not a git checkout" >&2
  exit 1
fi

if [[ ! -d "$dir" ]]; then
  echo "cloning your nixpkgs fork to $dir (shallow: 1 build of history is plenty)"
  git clone --depth=1 "https://github.com/$fork/nixpkgs" "$dir"
  remote="upstream"
else
  remote="$(git -C "$dir" remote | grep -x upstream || true)"
  if [[ -z "$remote" ]]; then
    git -C "$dir" remote add upstream https://github.com/NixOS/nixpkgs
    remote=upstream
  fi
fi

# Always work from a clean, current base; a half-finished previous run loses.
echo "syncing with $remote/master"
git -C "$dir" fetch --depth=1 "$remote" master
git -C "$dir" checkout -B uncl "$remote/master"

# Refuse if upstream beat us to it (or published an older version we'd shadow).
if [[ -e "$pkg_dst_dir" ]]; then
  if git -C "$dir" cat-file -e "$remote/master:pkgs/by-name/un/uncl/package.nix" 2>/dev/null; then
    echo "nixpkgs already has pkgs/by-name/un/uncl/package.nix; nothing to do" >&2
    echo "(to change it, edit the file in $dir and open an update PR instead)" >&2
    exit 1
  fi
fi

mkdir -p "$pkg_dst_dir"
cp "$pkg_src" "$pkg_dst_dir/package.nix"
git -C "$dir" add "pkgs/by-name/un/uncl/package.nix"
git -C "$dir" commit -m "uncl: init at $pkg_version"

# ── maintainers ──────────────────────────────────────────────────────────────
# A separate commit, as maintainers/README.md asks. Skipped when the package's
# meta.maintainers does not name the handle, because nixpkgs would then reject
# an entry nobody references.
if [[ -n "$maintainer" ]] && grep -q "maintainers = with lib.maintainers; \[ $maintainer \]" "$pkg_dst_dir/package.nix"; then
  if grep -qE "^  $maintainer = \{" "$dir/maintainers/maintainer-list.nix"; then
    echo "maintainers/maintainer-list.nix already has $maintainer"
  else
    read -r name email < <(git -C "$root" log -1 --format='%an %ae' 2>/dev/null || echo "$maintainer")
    github_id="$(curl -fsSL "https://api.github.com/users/$maintainer" | sed -n 's/.*"id": *\([0-9]*\).*/\1/p' | head -n1)"
    [[ -n "$github_id" ]] || { echo "could not look up the GitHub id of $maintainer" >&2; exit 1; }
    python3 - "$dir/maintainers/maintainer-list.nix" "$maintainer" "$name" "$email" "$github_id" <<'PY'
import sys
path, handle, name, email, github_id = sys.argv[1:]
with open(path) as f:
    lines = f.readlines()
entry = (
    f"  {handle} = {{\n"
    f'    email = "{email}";\n'
    f'    github = "{handle}";\n'
    f"    githubId = {github_id};\n"
    f'    name = "{name}";\n'
    f"  }};\n"
)
# keep-sorted block: insert before the first top-level handle that sorts after.
start = next(i for i, l in enumerate(lines) if "keep-sorted start" in l)
end = next(i for i, l in enumerate(lines) if "keep-sorted end" in l)
insert_at = None
for i in range(start + 1, end):
    l = lines[i]
    if l.startswith("  ") and not l.startswith("   ") and " = {" in l:
        other = l.strip().split(" = {")[0]
        if other.lower() > handle.lower():
            insert_at = i
            break
if insert_at is None:
    insert_at = end
lines.insert(insert_at, entry)
with open(path, "w") as f:
    f.writelines(lines)
print(f"added {handle} to maintainer-list.nix (sorted insert)")
PY
    git -C "$dir" add maintainers/maintainer-list.nix
    git -C "$dir" commit -m "maintainers: add $maintainer"
  fi
elif [[ -n "$maintainer" ]]; then
  echo "nix/package.nix does not list $maintainer in meta.maintainers; skipping the maintainer commit" >&2
fi

cat <<EOF

ready in $dir on branch uncl:
$(git -C "$dir" log --oneline "$remote/master"..HEAD | sed 's/^/  /')

next, from $dir:

  git push --force-with-lease origin uncl
  gh pr create --repo NixOS/nixpkgs --head $fork:uncl \\
    --title "uncl: init at $pkg_version" \\
    --body-file <(scripts from this repo)/nixpkgs-pr-body.sh

before you push, tick what you actually ran:
  nix-build -A uncl && ./result/bin/uncl --version
  nix run .#uncl -- --version          # from this repository's flake
  nixpkgs-review pr --post-result <number>   # after the PR exists
EOF
