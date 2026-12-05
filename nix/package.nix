# The nixpkgs derivation for uncl.
#
# This is the single source of truth for both:
#   * flake.nix at the repository root, so `nix run github:even-zero/uncl` builds
#     the same package nixpkgs would;
#   * the pull request that adds nixpkgs' `pkgs/by-name/un/uncl/package.nix`
#     (scripts/prepare-nixpkgs-pr.sh copies this file there).
#
# Keep it buildable from a bare nixpkgs `callPackage`: only arguments that are
# top-level attributes in nixpkgs.
{
  lib,
  fetchFromGitHub,
  nix-update-script,
  rustPlatform,
  versionCheckHook,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "uncl";
  version = "0.1.16";

  src = fetchFromGitHub {
    owner = "even-zero";
    repo = "uncl";
    tag = "v${finalAttrs.version}";
    hash = "sha256-3fgbpQ/QyhnbtK+al+zKIkj3zByWM4X5gMiVyu2XSh0=";
  };

  cargoHash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";

  # `cargo test --all-targets` runs in the sandbox as part of the build (the
  # suite is hermetic: temp files and pure logic, no terminal, no network). The
  # install check then proves the shipped binary starts and prints the version
  # it was built as.
  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Single, toggleable, resizable floating terminal window, an accomplice to your worst terminal misdeeds";
    homepage = "https://github.com/even-zero/uncl";
    changelog = "https://github.com/even-zero/uncl/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "uncl";
    platforms = lib.platforms.unix;
  };
})
