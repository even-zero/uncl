#!/usr/bin/env bash
# Assemble the nixpkgs pull request for uncl from the files in this repository.
#
#   scripts/prepare-nixpkgs-pr.sh --fork <your-github-user>
#                                 [--maintainer <handle>] [--dir ../nixpkgs]
#
# nix/package.nix is copied to pkgs/by-name/un/uncl/package.nix with one
# deliberate difference: meta.maintainers names the maintainer. The repository
# file ships `maintainers = [ ];` because the flake builds against a nixpkgs
# that does not know the handle yet, and `lib.maintainers.<unknown>` is an
# evaluation error; nixpkgs requires a maintainer for a new package, so the
# copy is where it is named.
#
# The branch is two commits, in the order nixpkgs' CONTRIBUTING.md asks for
# (the maintainer entry first, then the package):
#
#   1. `maintainers: add <handle>` — maintainers/maintainer-list.nix, sorted
#      inside the keep-sorted block
#   2. `uncl: init at <version>` — pkgs/by-name/un/uncl/package.nix
#
# It clones (or reuses) your nixpkgs fork at ../nixpkgs, syncs it with upstream
# master, writes those commits, and prints the push + PR commands. Nothing is
# pushed for you, and re-running is safe.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fork=""
dir="$root/../nixpkgs"
maintainer="surajsharma"

while (($# > 0)); do
  case "$1" in
    --fork) fork="${2:?--fork needs a GitHub user}"; shift 2 ;;
    --maintainer) maintainer="${2:?--maintainer needs a handle}"; shift 2 ;;
    --dir) dir="${2:?--dir needs a path}"; shift 2 ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$fork" ]] || { echo "missing --fork <your-github-user>" >&2; exit 1; }

pkg_src="$root/nix/package.nix"
pkg_rel="pkgs/by-name/un/uncl/package.nix"
pkg_version="$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$pkg_src")"
pkg_hash="$(sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' "$pkg_src")"
[[ -n "$pkg_version" && -n "$pkg_hash" ]] || { echo "cannot read nix/package.nix" >&2; exit 1; }

commit_as_maintainer() { # <message>
  git -C "$dir" -c user.name="$maintainer" \
    -c user.email="$maintainer@users.noreply.github.com" commit -q -m "$1"
}

if [[ -e "$dir" && ! -d "$dir/.git" ]]; then
  echo "$dir exists but is not a git checkout" >&2
  exit 1
fi

if [[ ! -d "$dir" ]]; then
  echo "cloning your nixpkgs fork to $dir (depth 1: one build's worth of history)"
  git clone --depth=1 "https://github.com/$fork/nixpkgs" "$dir"
  git -C "$dir" remote add upstream https://github.com/NixOS/nixpkgs
elif ! git -C "$dir" remote | grep -qx upstream; then
  git -C "$dir" remote add upstream https://github.com/NixOS/nixpkgs
fi

# Always work from a clean, current base; a half-finished previous run loses.
echo "syncing with upstream/master"
git -C "$dir" fetch --depth=1 upstream master
git -C "$dir" checkout -q -B uncl FETCH_HEAD

if git -C "$dir" cat-file -e "upstream/master:$pkg_rel" 2>/dev/null; then
  echo "nixpkgs already has $pkg_rel; nothing to do" >&2
  echo "(to change it, edit that file in $dir and open an update PR instead)" >&2
  exit 1
fi

# ── 1. maintainers/maintainer-list.nix ───────────────────────────────────────
if grep -qE "^  $maintainer = \{" "$dir/maintainers/maintainer-list.nix"; then
  echo "maintainers/maintainer-list.nix already has $maintainer"
else
  user_json="$(curl -fsSL "https://api.github.com/users/$maintainer")" ||
    { echo "could not look up $maintainer on GitHub" >&2; exit 1; }
  python3 - "$dir/maintainers/maintainer-list.nix" "$maintainer" "$user_json" <<'PY'
import json, sys
path, handle, raw = sys.argv[1], sys.argv[2], sys.argv[3]
user = json.loads(raw)
entry = (
    f"  {handle} = {{\n"
    f'    email = "{user["id"]}+{handle}@users.noreply.github.com";\n'
    f'    github = "{handle}";\n'
    f"    githubId = {user['id']};\n"
    f'    name = "{user.get("name") or handle}";\n'
    f"  }};\n"
)
lines = open(path).readlines()
start = next(i for i, l in enumerate(lines) if "keep-sorted start" in l)
end = next(i for i, l in enumerate(lines) if "keep-sorted end" in l)
insert_at = end
for i in range(start + 1, end):
    l = lines[i]
    if l.startswith("  ") and not l.startswith("   ") and " = {" in l:
        if l.strip().split(" = {")[0].lower() > handle.lower():
            insert_at = i
            break
lines.insert(insert_at, entry)
open(path, "w").writelines(lines)
print(f"added {handle} to maintainer-list.nix (sorted insert)")
PY
  git -C "$dir" add maintainers/maintainer-list.nix
  commit_as_maintainer "maintainers: add $maintainer"
fi

# ── 2. the package, with the maintainer named ────────────────────────────────
# The repository copy explains, in comments above the list, why it is empty
# here; a nixpkgs reviewer does not need that story, so the comment goes and the
# line is replaced together with it.
mkdir -p "$dir/$(dirname "$pkg_rel")"
python3 - "$pkg_src" "$dir/$pkg_rel" "$maintainer" <<'PY'
import re, sys
src, dst, handle = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(src).read()
block = re.compile(r"(?:[ ]*#[^\n]*\n)*[ ]*maintainers = \[ \];[ ]*\n")
new, count = block.subn(
    f"    maintainers = with lib.maintainers; [ {handle} ];\n", text, count=1
)
if count != 1:
    sys.exit("could not put the maintainer into meta.maintainers")
open(dst, "w").write(new)
PY
git -C "$dir" add "$pkg_rel"
commit_as_maintainer "uncl: init at $pkg_version"

cat <<EOF

ready in $dir on branch uncl:
$(git -C "$dir" log --oneline upstream/master..HEAD | sed 's/^/  /')

next, from $dir:

  git push origin uncl
  gh pr create --repo NixOS/nixpkgs --head $fork:uncl \\
    --title "uncl: init at $pkg_version" \\
    --body-file <(cd $root && NIXPKGS_MAINTAINER=$maintainer scripts/nixpkgs-pr-body.sh)

before you push, tick what you actually ran:
  nix-build -A uncl && ./result/bin/uncl --version
  nix-build lib/tests/maintainers.nix            # the maintainer-list test
  nixpkgs-review pr --post-result <number>       # after the PR exists

the derivation itself already builds in this repository's CI on x86_64-linux
and aarch64-linux; the nixpkgs PR's CI re-proves it against nixpkgs' rustc.
EOF
