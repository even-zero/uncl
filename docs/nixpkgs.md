# adding uncl to nixpkgs

"Publishing to NixOS" means one pull request to [NixOS/nixpkgs], because a
package in nixpkgs is what makes `nix shell nixpkgs#uncl` and
`environment.systemPackages = [ pkgs.uncl ]` work. Everything needed for that
PR is in this repository; this page is the runbook.

Scope: adding a package only — no NixOS module, no `services.uncl`. uncl is a
per-shell UI, not a daemon, so `pkgs.uncl` is the whole feature.

## one-time setup

You need a GitHub fork of nixpkgs and a local Nix (only for the final
verification; the PR text and files do not need it):

```sh
gh repo fork NixOS/nixpkgs --clone=false
```

Contributing to nixpkgs as a person is a requirement of their
[automation/AI policy][ai]: the PR must be reviewed, understood, and owned by
you before it goes out.

Do the work on a normal branch of the fork (`uncl` below), not on `master`.

## 1. build the PR

```sh
# your fork's GitHub user, and the maintainer handle nix/package.nix lists
scripts/prepare-nixpkgs-pr.sh --fork <you> --maintainer surajsharma
```

**Before this step the pinned source must contain `nix/package.nix`.** Copying
the file into nixpkgs is not enough: the build fetches `src`, and a tag that
predates this packaging has nothing to build. `scripts/check-nix.sh` fails on a
`rev` whose checkout lacks the file; for a tag that lacks it, use the next
release (see [`docs/nix.md`](nix.md#the-first-release-that-carries-nix), which
also covers pinning a commit as a stopgap).

That clones your fork to `../nixpkgs` (or reuses it), syncs it with
`NixOS/nixpkgs` master, copies `nix/package.nix` to
`pkgs/by-name/un/uncl/package.nix`, and — when `meta.maintainers` names you —
inserts you into `maintainers/maintainer-list.nix` as its own
`maintainers: add <handle>` commit, sorted where `keep-sorted` expects.

## 2. verify (needs a Nix with the sandbox enabled)

```sh
cd ../nixpkgs
nix-build -A uncl && ./result/bin/uncl --version   # prints "uncl 0.1.16"
# (a cargoHash mismatch, if Cargo.lock moved since the pin, prints the hash to
#  paste in; no Nix build can copy it for you)
nix shell .#uncl --command uncl --doctor            # optional smoke test

# the package's own checks, the way CI runs them:
nix-build -A uncl.tests
```

Also worth a look:

```sh
nixpkgs-review pr <number> --post-result   # once the PR exists: builds on aarch64/darwin
nix run github:even-zero/uncl -- --version # the flake in this repo, same package
```

## 3. open it

```sh
git push --force-with-lease origin uncl
NIXPKGS_MAINTAINER=surajsharma \
  ../uncl/scripts/nixpkgs-pr-body.sh > /tmp/uncl-pr.md
gh pr create --repo NixOS/nixpkgs --head <you>:uncl \
  --title "uncl: init at 0.1.16" --body-file /tmp/uncl-pr.md
```

Before you send it, tick the boxes you actually ran in the body, and follow
nixpkgs' [automation/AI policy][ai]: every contribution needs a responsible
person in the loop, and non-trivial automation has to be disclosed (in the PR
text, and with an `Assisted-by:` trailer if it produced commit content).

<details>
<summary>if a maintainer asks for changes</summary>

Change `nix/package.nix` **in this repository first**, keep
`scripts/check-nix.sh` green, then copy it into the fork
(`cp nix/package.nix ../nixpkgs/pkgs/by-name/un/uncl/package.nix`) and fold it
into the `uncl: init at …` commit. The upstream file and the nixpkgs file
staying byte-identical is the point.
</details>

## what a reviewer will look at

* `pkgs/by-name/un/uncl/package.nix` — a `rustPlatform.buildRustPackage`:
  * `src = fetchFromGitHub { tag = "v${version}"; }`
  * `cargoHash` — depends only on `Cargo.lock`, so updates to it are rare
  * tests: they run in-sandbox during the build (no hooks needed — the suite is
    hermetic), plus `versionCheckHook`
  * `passthru.updateScript = nix-update-script { }` — after this merges, the
    `@r-ryantm` bot bumps `version`/`src` hashes automatically on new tags
  * `meta.platforms = lib.platforms.unix` — Windows would need a different
    package, and nixpkgs does not ship Windows software
* `maintainers/maintainer-list.nix` — an add-only commit, per
  `maintainers/README.md`.

## after it merges

* new tags are picked up by r-ryantm; `cargoHash` only needs a hand when
  `Cargo.lock` changes.
* keep this repository's `nix/package.nix` in sync with `pkgs/by-name/un/uncl`
  (same file, same commit message discipline).
* the flake (`nix run github:even-zero/uncl`) keeps working independently of
  nixpkgs, which is handy before the PR lands and for unreleased builds.

[nixpkgs]: https://github.com/NixOS/nixpkgs
[ai]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md#automationai-policy
