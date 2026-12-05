{
  description = "uncl: a single, toggleable floating terminal window";

  outputs =
    {
      self,
      nixpkgs,
    }:
    let
      # x86_64-darwin is not here: nixos-unstable (26.11) dropped it, and
      # `legacyPackages.x86_64-darwin` is now an evaluation error. Intel Macs
      # can still install the prebuilt archive attached to each release.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (system: {
        default = nixpkgs.legacyPackages.${system}.callPackage ./nix/package.nix { };
        uncl = self.packages.${system}.default;
      });

      # `nix fmt`: the same formatter CI checks with.
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);

      # A dev shell would be `cargo` + `python3` + `curl`; the readme already
      # asks for a Rust toolchain and the scripts only need python3 and curl,
      # so there is none on purpose.
    };

  # one pinned nixpkgs for every platform in `systems`
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
}
