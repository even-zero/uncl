# adding uncl to nixpkgs

`nix-shell -p uncl`, `pkgs.uncl` in `environment.systemPackages`,
`nix profile add nixpkgs#uncl`, and a search.nixos.org hit all come from the
same thing: **a merged package in [NixOS/nixpkgs]** at
`pkgs/by-name/un/uncl/package.nix`. There is no other way in — search.nixos.org
indexes the nixpkgs channels themselves, so the package has to be merged, then
the channels rebuilt.

This page is the runbook from "the files are ready" to "search finds it".

The branch is two commits, because nixpkgs asks for exactly that:

1. `maintainers: add surajsharma` — the add-only entry in
   `maintainers/maintainer-list.nix`, first: `meta.maintainers` has to name a
   registered handle, and an unregistered one is an evaluation error
2. `uncl: init at 0.1.16` — `pkgs/by-name/un/uncl/package.nix`, which is
   [`nix/package.nix`](../nix/package.nix) with `meta.maintainers` filled in

The repository's own copy keeps `maintainers = [ ];` on purpose: the flake and
the no-flake route build against a pinned nixpkgs that does not know the handle
yet, and `lib.maintainers.surajsharma` there is an evaluation error. Only the
nixpkgs copy names it — the two files differ in that one line, and
`scripts/prepare-nixpkgs-pr.sh` produces it.

## the timeline

| step | what happens | what you do |
| --- | --- | --- |
| open the PR | two commits on a branch of your nixpkgs fork | below |
| CI + review | ofborg builds it, a committer reviews; expect a few days to a couple of weeks | answer review; small change requests usually land in the package commit itself |
| merge | lands on `master` | nothing |
| `master` channel | Hydra rebuilds `nixpkgs-unstable`, then channels.nixos.org republishes — the window is roughly a day, depending on the build | nothing |
| **search.nixos.org** | indexes the **stable** channels, not `master`; the package appears there when the next release branch is cut (or if it is backported) | nothing, or ask for a backport |
| `nix-channel` users | `nix-channel --update` — `nixos-unstable` within a day of merge, `nixos-26.11` only if the release branch got it | `nix-shell -p uncl` |

So, concretely:

* **immediately after merge**, flakes pinned to `master` already resolve
  `nix profile add nixpkgs#uncl`, but `nix-shell -p uncl` with the *stable*
  channel and the search page still do not show it;
* **within about a day** of merge, `nixos-unstable` carries it, so
  `nix-shell -p uncl` works on unstable;
* **once the next release is cut** (26.11 → 27.05, or if a committer backports
  with the `backport release-26.11` label, whichever comes first),
  `nix-profile` on a stable channel and **search.nixos.org** show it.

Backports matter here: `backport release-26.11` is only handled for people in
the maintainers team, which you join automatically the first time a maintainer
entry of yours is merged. So the shortest honest path to a search hit on the
*current* stable release is: merge, then backport once you can.

## 1. one-time setup

You need a fork of nixpkgs and a local Nix (for the last verification steps:
the branch itself only needs git, curl and python3):

```sh
gh repo fork NixOS/nixpkgs --clone=false
```

That one command needs a GitHub credential that can **create repositories**: a
fork is a repository, and a token scoped to a single repository (the kind an
agent sandbox usually gets) answers `403 Resource not accessible by integration`
to both the fork and a push at `NixOS/nixpkgs`. Nixpkgs itself never grants a
non-maintainer push access, so a token that can only write to
`even-zero/uncl` cannot open this PR — do the fork and the push from a machine
logged in as you (`gh auth login`).

Contributing to nixpkgs as a person is a requirement of their
[automation/AI policy][ai]: the PR must be reviewed, understood and owned by
you before it goes out, and non-trivial automation used to produce it has to be
disclosed in the PR text.

## 2. build the branch

```sh
scripts/prepare-nixpkgs-pr.sh --fork <you>          # --maintainer surajsharma is the default
```

That works in `../nixpkgs` — your fork, or a plain upstream clone; both are
fine — syncs with `NixOS/nixpkgs` master, writes the two commits above, and
prints the push + PR commands. In a clone of upstream it adds a `fork` remote
and points the branch's push at it, so `git push` cannot land on
`NixOS/nixpkgs` by accident. It refuses if nixpkgs already has the package
(someone beat us to it). Nothing is pushed for you.

To prove the result before pushing — the same check CI runs as the `copy` job —
use:

```sh
scripts/check-nixpkgs-copy.sh            # clones a sparse nixpkgs into a tmpdir
scripts/check-nixpkgs-copy.sh --dir ../nixpkgs   # or reuse a checkout
```

It asserts the branch is two commits in nixpkgs' order and that
`pkgs/by-name/un/uncl/package.nix` is `nix/package.nix` changed *only* in
`meta.maintainers` — so what nixpkgs builds is literally the derivation this
repository's `nix build` already produced.

Without the script (already-prepared branch as a patch, git only — added to the
fork, never to a clone of upstream):

```sh
git am /path/to/uncl/nixpkgs-uncl-<version>.patch
git remote add fork https://github.com/<you>/nixpkgs   # if not there yet
git push fork uncl
```

The patch is a local artifact: `git -C ../nixpkgs format-patch upstream/master`
regenerates it from the branch, and it is gitignored so a stale copy cannot
ride along with a release.

## 3. verify (a Nix with the sandbox enabled)

```sh
cd ../nixpkgs
nix-build -A uncl && ./result/bin/uncl --version   # prints "uncl 0.1.16"
nix-build lib/tests/maintainers.nix                # the maintainer-list test
nix run .#uncl -- --version                        # same derivation, from here
```

The two hashes are already derived from the tag and the lockfile by
`scripts/check-nix.sh`; the build above is the proof Nix agrees with that
arithmetic. The same derivation already builds in this repository's CI on
x86_64-linux and aarch64-linux (`.github/workflows/nix.yml`, and `pr-check` for
the branch), including `versionCheckHook` running `uncl --version`.

## 4. open it

From `../nixpkgs` (the prep script prints exactly this, with the remote name and
`--head` it configured):

```sh
git push fork uncl          # or `git push origin uncl` if ../nixpkgs is the fork
gh pr create --repo NixOS/nixpkgs --head <you>:uncl \
  --title "uncl: init at 0.1.16" \
  --body-file <(cd ../uncl && NIXPKGS_MAINTAINER=<you> scripts/nixpkgs-pr-body.sh)
```

Tick only the boxes you actually ran in the body, and disclose automation per
the [AI policy][ai].

Once it exists, `nixpkgs-review pr <number> --post-result` builds it on the
review machines — worth running yourself before a reviewer asks.

<details>
<summary>if a maintainer asks for changes</summary>

Change `nix/package.nix` **in this repository first** (a comment that only
makes sense upstream is a hint the change belongs in the docs instead), keep
`scripts/check-nix.sh` green, then re-run
`scripts/prepare-nixpkgs-pr.sh --fork <you>` — it rewrites the branch from the
current file, so the fork never carries a second copy that drifts.

Merging is squash-or-rebase by nixpkgs' bots; commit hygiene only has to hold
at review time, so `git commit --amend` / `git rebase -i` before pushing is
normal.
</details>

## what a reviewer will look at

* `pkgs/by-name/un/uncl/package.nix` — a `rustPlatform.buildRustPackage`:
  * `src = fetchFromGitHub { tag = "v0.1.16"; }` — the release tag
  * `cargoHash` — fixed-output, moves only with `Cargo.lock`
  * the crate's tests run in the sandbox during the build (the suite is
    hermetic), plus `versionCheckHook`
  * `makeBinaryWrapper` puts `wl-clipboard`, `xclip`, `xsel` and `xdg-utils` on
    the wrapped binary's `PATH`: uncl shells out to them for copy/paste and for
    clicking links, and a review machine has none of them
  * `passthru.updateScript = nix-update-script { }` — after this merges,
    `r-ryantm` bumps `version` and `src.hash` on its own when `v<version>` tags
    appear
  * `meta.platforms = lib.platforms.unix`; Windows is not nixpkgs' business
* `maintainers/maintainer-list.nix` — an add-only commit, per
  `maintainers/README.md`

## after it merges

* new tags are picked up by `r-ryantm`; a release that moved `Cargo.lock`
  needs `cargoHash` refreshed (a build log has the value, or
  `scripts/cargo-deps-hash.py` computes it)
* keep this repository's `nix/package.nix` and
  `pkgs/by-name/un/uncl/package.nix` in step — they differ only in
  `meta.maintainers` — and let `scripts/prepare-nixpkgs-pr.sh` be what writes
  the nixpkgs side, so there is one place to edit
* the flake (`nix run github:even-zero/uncl`) keeps working independently of
  nixpkgs, which is handy for unreleased builds between merges

[nixpkgs]: https://github.com/NixOS/nixpkgs
[ai]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md#automationai-policy
