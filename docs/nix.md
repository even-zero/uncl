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

## updating the version

The release workflow (`dev` branch) tags a new version. After the tag exists:

```sh
# in this repository
scripts/check-nix.sh --update     # rewrites the src hash if the tag changed
$EDITOR nix/package.nix           # bump version, and paste the real cargoHash
nix build .#uncl                  # if cargoHash was a placeholder, nix tells you
                                  # the correct one ("got: sha256-...") in the error
```

`cargoHash` only changes when `Cargo.lock` changes (dependency updates), not on
every release — and only a real Nix build can compute it (it hashes the vendored
crate sources). The placeholder in `nix/package.nix` exists so the file is
obviously incomplete rather than subtly wrong until the first build fills it in.

## notes

* Linux uses glibc; musl targets get the same features (`portable-pty` needs
  libc termios, which musl has).
* Darwin builds need a recent enough deployment target; the package uses the
  platform default, which matches what the prebuilt release archives support.
* man pages: uncl has no man page upstream (its `--help` and `--doctor` output is
  the documentation), so none are installed.
* shell completion: none generated; `uncl` takes no arguments beyond `--fresh`,
  `--doctor`, `--version` and `--help`.
