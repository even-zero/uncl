# nix

uncl can be installed with Nix, either straight from this repository's flake or
(once the pending nixpkgs pull request lands) from `pkgs.uncl` in nixpkgs.

## from this repository (flake)

```sh
# run it once, no install
nix run github:even-zero/uncl

# install it into your profile
nix profile install github:even-zero/uncl

# from a checkout
nix build .#uncl && ./result/bin/uncl --version
```

The flake builds the same derivation as nixpkgs, on `x86_64-linux`,
`aarch64-linux` and `aarch64-darwin`. Both Linux architectures are built in CI
(`.github/workflows/nix.yml`); the Darwin output is evaluated, and the same
derivation builds there the x86_64 release archive already is. `x86_64-darwin` is left out on purpose:
current nixpkgs dropped Intel macOS support (the prebuilt release archive is
still there for those machines).

With a NixOS or home-manager configuration and flakes enabled:

```nix
{
  inputs.uncl.url = "github:even-zero/uncl";
  # ...
  environment.systemPackages = [ inputs.uncl.packages.${pkgs.system}.default ];
  # home-manager: home.packages = [ inputs.uncl.packages.${pkgs.system}.default ];
}
```

Without flakes (pass `pkgs` from your pinned nixpkgs; without channels,
`import (builtins.fetchTarball ".../nixpkgs/archive/<rev>.tar.gz") { }` works):

```nix
{ pkgs }:
let
  uncl = pkgs.callPackage (builtins.fetchTarball {
    url = "https://github.com/even-zero/uncl/archive/v0.1.16.tar.gz";
    # same value as `src.hash` in nix/package.nix: a GitHub tarball has its
    # single top-level directory stripped before hashing
    sha256 = "sha256-3fgbpQ/QyhnbtK+al+zKIkj3zByWM4X5gMiVyu2XSh0=";
  } + "/nix/package.nix") { };
in
pkgs.mkShell { packages = [ uncl ]; }
```

## from nixpkgs

`pkgs/by-name/un/uncl/package.nix` is the intended home in nixpkgs; see
[`docs/nixpkgs.md`](nixpkgs.md) for the pull request that adds it. Once merged:

```nix
environment.systemPackages = [ pkgs.uncl ];
```

## how the packaging pieces fit

| file | role |
| --- | --- |
| `nix/package.nix` | the derivation. Built from the `v<version>` release tag with `rustPlatform.buildRustPackage`; the crate's tests run in the Nix sandbox as part of the build, and `versionCheckHook` checks the installed binary's `--version`. |
| `flake.nix` | exposes `nix/package.nix` as `packages.<system>.default`, plus `formatter` (nixfmt). |
| `scripts/check-nix.sh` | pins check: Cargo.toml version == `nix/package.nix` version, and the NAR hash of the release tarball matches `src.hash`. Runs in CI. |
| `scripts/prepare-nixpkgs-pr.sh` | assembles the nixpkgs pull request (by-name file, optional `maintainers:` commit). |

There is deliberately **no** `flake.nix` `nixpkgs` input pin in the package
itself: `nix/package.nix` must keep working with nothing but a plain
`callPackage`, which is what nixpkgs does.

## the first release that carries nix/

`v0.1.16` was tagged before `nix/` existed, so that tag's tarball has no
`nix/package.nix` and cannot be packaged. A package's version also has to match
the source it builds (the binary prints its Cargo version, and `versionCheckHook`
fails the build otherwise), so a package cannot simply claim `0.1.16` while
building from a later commit. Two honest routes:

1. **wait for the next tag** (the recommended one). Bump the version in
   `Cargo.toml` and `nix/package.nix` together, land that on `dev`, and release:
   the next `vX.Y.Z` contains `nix/` and builds as `uncl X.Y.Z`.

2. **only if no tag will exist for a while**, pin the packaging commit and keep
   `version` equal to what that commit's `Cargo.toml` says:

   ```nix
   version = "0.1.16";            # Cargo.toml at the commit below, too
   src = fetchFromGitHub {
     owner = "even-zero";
     repo = "uncl";
     # nix/package.nix first appears here; no tag contains it yet
     rev = "<commit sha>";
     hash = "sha256-...";
   };
   ```

   nixpkgs spells this `version = "0.1.16-unstable-<date>"` — that cannot be
   used here: `--version` would print `0.1.16` and the install check would fail.
   Prefer route 1.

`scripts/check-nix.sh` enforces the parts that bite:
`Cargo.toml` == `nix/package.nix` version, the pinned `rev` checkout actually
contains `nix/package.nix`, a `rev` is not used when the tag already has the
same version, and the source hash is right (for a tag, Nix strips the tarball's
top directory; a single-commit `rev` tarball has none, so the two hash
differently — the script uses the right rule for each).

After the tag exists, updates are mechanical:

```sh
scripts/check-nix.sh --update     # rewrites the src hash for the new tag/rev
$EDITOR Cargo.toml nix/package.nix  # bump both versions
nix build .#uncl                  # cargoHash only moves when Cargo.lock moves;
                                  # a build tells you the new one if it does
```

`cargoHash` hashes the vendored crate sources, so it only changes when
`Cargo.lock` changes (dependency updates), and only a real Nix build can compute
it.

## notes

* Linux uses glibc; musl targets get the same features (`portable-pty` needs
  libc termios, which musl has).
* Darwin builds need a recent enough deployment target; the package uses the
  platform default, which matches what the prebuilt release archives support.
* man pages: uncl has no man page upstream (its `--help` and `--doctor` output is
  the documentation), so none are installed.
* shell completion: none generated; `uncl` takes no arguments beyond `--fresh`,
  `--doctor`, `--version` and `--help`.
