# nix

uncl installs with Nix in two ways: from this repository's flake right now, and
from nixpkgs (`pkgs.uncl`) once [the pull request](nixpkgs.md) is merged.

## from nixpkgs

After the merge (and, for the *stable* channel and search.nixos.org, after the
next channel bump — [the timeline](nixpkgs.md#the-timeline)), the usual spellings
all resolve:

```sh
nix-shell -p uncl
nix shell nixpkgs#uncl
nix profile add nixpkgs#uncl
```

```nix
# configuration.nix / home-manager
environment.systemPackages = [ pkgs.uncl ];   # home.packages = [ pkgs.uncl ];
```

Until then they do not: search.nixos.org indexes the nixpkgs channels, so there
is no way to be listed before the package is merged. The flake below works
today and is the same derivation the PR adds.

## from this repository (flake)

Works today, no PR needed:

```sh
# run it once
nix run github:even-zero/uncl

# install it into your profile
nix profile install github:even-zero/uncl

# from a checkout
nix build .#uncl && ./result/bin/uncl --version
```

With flakes in a NixOS or home-manager configuration:

```nix
{
  inputs.uncl.url = "github:even-zero/uncl";
  # ...
  environment.systemPackages = [ inputs.uncl.packages.${pkgs.system}.default ];
  # home-manager: home.packages = [ inputs.uncl.packages.${pkgs.system}.default ];
}
```

Without flakes (any pinned `pkgs`; with neither channels nor flakes,
`import (builtins.fetchTarball "https://github.com/NixOS/nixpkgs/archive/<rev>.tar.gz") { }`
is the nixpkgs side):

```nix
{ pkgs }:
let
  uncl = pkgs.callPackage (builtins.fetchTarball {
    # any commit that carries nix/package.nix, e.g. one on master
    url = "https://github.com/even-zero/uncl/archive/<commit>.tar.gz";
    # `nix-prefetch-url --unpack <url>`, then `nix hash convert --to sri`
    sha256 = "<nar hash of that tarball>";
  } + "/nix/package.nix") { };
in
pkgs.mkShell { packages = [ uncl ]; }
```

`nix/package.nix` is a normal nixpkgs derivation — it takes only `callPackage`
arguments — so this route needs neither flake support nor a `flake.lock` change.
The derivation itself builds the `v<version>` tag, not the commit the file came
from, which is why the tarball only has to be new enough to contain the file.

The flake builds `x86_64-linux`, `aarch64-linux` and `aarch64-darwin` (Darwin is
evaluated in CI — GitHub has no free Intel Mac runner — and it is the same
derivation that builds the aarch64 macOS release archive). `x86_64-darwin` is
left out on purpose: current nixpkgs dropped Intel macOS, and Intel Macs can
still use the prebuilt archive attached to each release.

## how the pieces fit

| file | role |
| --- | --- |
| `nix/package.nix` | the derivation. `rustPlatform.buildRustPackage` over the `v<version>` release tag; the crate's tests run in the sandbox as part of the build; `versionCheckHook` checks the installed binary's `--version`; clipboard and `xdg-open` helpers are wrapped into its `PATH` on Linux. |
| `flake.nix` | `packages.<system>.{default,uncl}` and `formatter` (nixfmt). |
| `scripts/check-nix.sh` | the pins: every version in the tree agrees, `src.hash` is the NAR hash of the pinned GitHub tarball, `cargoHash` matches Cargo.lock. `--update-version <v>` moves the pins to a new tag. Runs in CI and needs no Nix. |
| `scripts/nar-hash.py` | NAR hash of a GitHub tarball, byte-compatible with `fetchFromGitHub` (its own docstring says why the rules are what they are). |
| `scripts/cargo-deps-hash.py` | the `cargoHash` for a given `Cargo.lock`, from the `.crate` files. |
| `scripts/prepare-nixpkgs-pr.sh` | assembles the nixpkgs pull request from `nix/package.nix`. |

There is deliberately **no** nixpkgs pin inside `nix/package.nix`: the file must
keep working under a plain `callPackage` from whatever nixpkgs evaluates it,
which is exactly what nixpkgs does.

## release → pin

The version is written in three places (`Cargo.toml`, `nix/package.nix`, and the
`v0.1.16` banner in `readme.md`), and the two hashes follow the tag. After a
release exists (a `v<version>` tag on the release commit, which the release
workflow pushes):

```sh
scripts/check-nix.sh --update-version 0.1.17   # versions, src.hash, cargoHash
scripts/check-nix.sh                           # re-verify (needs network)
nix build .#uncl && ./result/bin/uncl --version
```

Commit the bump on `dev` so the next release tag carries it. nixpkgs' `r-ryantm`
bot only moves `version` — a release whose `Cargo.lock` did not change needs
nothing else, and one that did shows up as a build log with the `cargoHash` to
paste in (or re-run `scripts/cargo-deps-hash.py`).

## what is deliberately not here

* **No `services.uncl` / NixOS module.** uncl is a per-shell UI, not a daemon;
  `pkgs.uncl` is the whole feature. Shell integration is the `UNCL_STARTED`
  snippet in the readme, which stays the user's choice.
* **No man page or completions**: upstream has neither (`--help` and `--doctor`
  are the documentation), and the argument surface is four flags.
* **No musl/static package**: it builds with the platform libc; nothing about
  uncl needs a static build.
* **No `devShell`**: the readme's build steps are `cargo` with the local
  toolchain, and the scripts only need `python3` and `curl`; a shell that
  mirrors them would be three packages long and pin a rustc nobody asked for.
