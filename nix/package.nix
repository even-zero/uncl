# uncl: a single, toggleable, resizable floating terminal window.
#
# This file has two homes: it is packages.default in the upstream flake.nix
# (https://github.com/even-zero/uncl), and it is what nixpkgs gets as
# pkgs/by-name/un/uncl/package.nix — the only difference being that nixpkgs'
# copy names a registered maintainer. Keep it buildable from a bare
# `callPackage` against any recent nixpkgs: no fetches of the upstream repo, no
# flake inputs, only top-level nixpkgs attributes as arguments.
{
  lib,
  stdenv,
  fetchFromGitHub,
  makeBinaryWrapper,
  nix-update-script,
  rustPlatform,
  versionCheckHook,
  wl-clipboard,
  xclip,
  xsel,
  xdg-utils,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "uncl";
  version = "0.1.16";

  # The release tag, not a commit: nixpkgs builds what was released. A Cargo
  # package only needs Cargo.toml, Cargo.lock and src/ to build, so this file
  # living on a commit after the tag is fine — the flake and nixpkgs share this
  # file, not the tag.
  src = fetchFromGitHub {
    owner = "even-zero";
    repo = "uncl";
    tag = "v${finalAttrs.version}";
    hash = "sha256-3fgbpQ/QyhnbtK+al+zKIkj3zByWM4X5gMiVyu2XSh0=";
  };

  # The crate sources, from Cargo.lock; fixed-output, so it only moves when the
  # lockfile does. scripts/cargo-deps-hash.py recomputes it (docs/nix.md) and
  # scripts/check-nix.sh compares the two where the crates are cached;
  # scripts/check-nix.sh --update-version <version> rewrites it on a release.
  cargoHash = "sha256-tB0y1i+f9J2FRr48gITI2VH5yD9HOutroOU+38yadco=";

  # The suite is hermetic (temp files and pure logic: no terminal, no network),
  # so `cargo test --all-targets` runs in the sandbox during the build. The
  # install check then proves the shipped binary runs and prints the version it
  # was built as — Cargo.toml at the tag says the same 0.1.16, and a mismatch
  # fails the package here, not on a user's machine.
  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;

  # Open URLs and clipboard access shell out to programs that only exist on a
  # user's PATH at runtime (xdg-open, wl-copy/wl-paste, xclip, xsel). Put them
  # on the wrapped binary's PATH so uncl's features work on a machine that
  # installs it without a desktop profile. Nothing runs at startup: the
  # programs are looked up when a link is clicked or the clipboard is asked.
  nativeBuildInputs = [ makeBinaryWrapper ];

  postInstall = lib.optionalString stdenv.hostPlatform.isLinux ''
    wrapProgram $out/bin/uncl \
      --prefix PATH : ${
        lib.makeBinPath [
          wl-clipboard
          xclip
          xsel
          xdg-utils
        ]
      }
  '';

  # nix-update can move version + src hash on its own: the tag is `v${version}`
  # and the lockfile hash is only consulted on build, so an update that does
  # not touch dependencies needs no hand edit.
  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Single, toggleable, resizable floating terminal window, an accomplice to your worst terminal misdeeds";
    longDescription = ''
      uncl is a terminal monoplexer: one floating terminal window, toggled with a
      single key, resizable and draggable with the mouse or the keyboard. It does
      not nest, and `exit` closes the float; the next toggle starts a fresh shell.
    '';
    homepage = "https://github.com/even-zero/uncl";
    changelog = "https://github.com/even-zero/uncl/releases/tag/v${finalAttrs.version}";
    downloadPage = "https://github.com/even-zero/uncl/releases";
    license = lib.licenses.mit;
    mainProgram = "uncl";
    platforms = lib.platforms.unix;
    # The nixpkgs copy names the maintainer here; see docs/nixpkgs.md. It is
    # empty in this repository so the flake evaluates against a nixpkgs that
    # does not list the handle yet (`lib.maintainers.<unknown>` is an error).
    maintainers = [ ];
  };
})
