# adding uncl to nixpkgs

"Publishing to NixOS" means one pull request to [NixOS/nixpkgs]: a package in
nixpkgs is what makes `nix shell nixpkgs#uncl` and
`environment.systemPackages = [ pkgs.uncl ]` work. Everything the PR needs lives
in this repository; this page is the runbook. The package itself is
[`nix/package.nix`](../nix/package.nix), copied verbatim.

Scope: a package, nothing else. No NixOS module, no `services.uncl`.

## one-time setup

You need a fork of nixpkgs and a local Nix (for the verification steps; building
the files does not need it):

```sh
gh repo fork NixOS/nixpkgs --clone=false
```

Contributing to nixpkgs as a person is a requirement of their
[automation/AI policy][ai]: the PR must be reviewed, understood and owned by
you before it goes out.

Do the work on a normal branch of your fork (named `uncl` below), not `master`.

## 1. build the PR

```sh
scripts/prepare-nixpkgs-pr.sh --fork <you> --maintainer surajsharma
```

It clones (or reuses) `../nixpkgs`, syncs with `NixOS/nixpkgs` master, copies
`nix/package.nix` to `pkgs/by-name/un/uncl/package.nix`, and — when
`meta.maintainers` names you — adds you to `maintainers/maintainer-list.nix` in
its own `maintainers: add <handle>` commit, sorted the way `keep-sorted`
expects. Nothing is pushed.

`nix/package.nix` ships with `maintainers = [ ];` until that step is done: an
entry in `maintainer-list.nix` that no package references is rejected, so the
two lines move together. The script warns if the handle is missing from the
package.

## 2. verify (needs a Nix with the sandbox enabled)

```sh
cd ../nixpkgs
nix-build -A uncl && ./result/bin/uncl --version   # prints "uncl 0.1.16"
nix build .#uncl && ./result/bin/uncl --doctor     # optional smoke test
```

The two hashes are already derived from the tag and the lockfile by
`scripts/check-nix.sh`; a build here is the proof Nix agrees with that
arithmetic. If a `cargoHash` mismatch is reported *and* `Cargo.lock` changed
since the pin, run `scripts/check-nix.sh --update-version <version>` in this
repository instead of pasting a hash into the fork.

Once the PR exists, `nixpkgs-review pr <number> --post-result` builds it on
x86_64-linux and cross-checks darwin; `nix run github:even-zero/uncl --
--version` builds the same derivation from this repository's flake.

## 3. open it

```sh
git push --force-with-lease origin uncl
NIXPKGS_MAINTAINER=surajsharma ../uncl/scripts/nixpkgs-pr-body.sh > /tmp/uncl-pr.md
gh pr create --repo NixOS/nixpkgs --head <you>:uncl \
  --title "uncl: init at 0.1.16" --body-file /tmp/uncl-pr.md
```

Tick only the boxes you actually ran in the body, and follow nixpkgs'
[automation/AI policy][ai]: every contribution needs a responsible person in the
loop, and non-trivial automation has to be disclosed (in the PR text, and with an
`Assisted-by:` trailer if it produced commit content).

<details>
<summary>if a maintainer asks for changes</summary>

Change `nix/package.nix` **in this repository first**, keep
`scripts/check-nix.sh` green, then copy it into the fork
(`cp nix/package.nix ../nixpkgs/pkgs/by-name/un/uncl/package.nix`) and fold the
change into the `uncl: init at …` commit. The upstream file and the nixpkgs file
staying byte-identical is the point.
</details>

## what a reviewer will look at

* `pkgs/by-name/un/uncl/package.nix` — a `rustPlatform.buildRustPackage`:
  * `src = fetchFromGitHub { tag = "v${version}"; }` — the release tag
  * `cargoHash` — fixed-output, moves only with `Cargo.lock`
  * tests run in the sandbox during the build (the suite is hermetic), plus
    `versionCheckHook`
  * `makeBinaryWrapper` puts `wl-clipboard`, `xclip`, `xsel` and `xdg-utils` on
    the wrapped binary's `PATH`: uncl shells out to them for copy/paste and for
    clicking links, and a review machine has none of them
  * `passthru.updateScript = nix-update-script { }` — after this merges,
    `r-ryantm` bumps `version` (tag `v${version}`) and `src.hash` on its own
  * `meta.platforms = lib.platforms.unix` — Windows would need a different
    package, and nixpkgs does not ship Windows software
* `maintainers/maintainer-list.nix` — an add-only commit, per
  `maintainers/README.md`.

## after it merges

* new tags are picked up by `r-ryantm`; a release that moved `Cargo.lock` needs
  the `cargoHash` refreshed (a build log has the value, or
  `scripts/cargo-deps-hash.py` computes it).
* keep this repository's `nix/package.nix` byte-identical to
  `pkgs/by-name/un/uncl/package.nix`; `scripts/check-nix.sh` cannot see the
  nixpkgs copy, so the PR review is where drift is caught.
* the flake (`nix run github:even-zero/uncl`) keeps working independently of
  nixpkgs — useful for unreleased builds.

[nixpkgs]: https://github.com/NixOS/nixpkgs
[ai]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md#automationai-policy
