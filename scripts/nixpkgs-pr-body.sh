#!/usr/bin/env bash
# Print a nixpkgs pull request body that matches the current checkout, so the
# package version and links in the text never drift from nix/package.nix.
#
#   scripts/nixpkgs-pr-body.sh > body.md
#
# With NIXPKGS_MAINTAINER set, the body names the maintainer commit that
# scripts/prepare-nixpkgs-pr.sh adds alongside the package.
#
# The "Things done" boxes start unticked: they record what *you* ran (nix build,
# nix run, nixpkgs-review), and only the person opening the PR can tick them
# truthfully. "Package tests" is pre-ticked only because versionCheckHook runs
# as part of the derivation itself, so every successful build has run it.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

version="$(sed -n 's/^  version = "\(.*\)";$/\1/p' nix/package.nix)"
maintainer="${NIXPKGS_MAINTAINER:-$(sed -n 's/^    maintainers = with lib\.maintainers; \[ \([^] ]*\) \];$/\1/p' nix/package.nix)}"

if [[ -z "$version" ]]; then
  echo "could not read the version from nix/package.nix" >&2
  exit 1
fi

maintainer_line=""
if [[ -n "$maintainer" ]]; then
  maintainer_line="- \`maintainers/maintainer-list.nix\`: add \`$maintainer\` (its own first commit, \`maintainers: add $maintainer\`)"$'\n'
fi

cat <<EOF
uncl is a terminal "monoplexer": one floating terminal window, toggled with a
single key, instead of a full multiplexer with sessions, panes and a config
language. This adds it to nixpkgs so it can be installed from NixOS, nix-darwin
or any nix profile — \`environment.systemPackages = [ pkgs.uncl ]\`,
\`nix-shell -p uncl\`, \`nix profile add nixpkgs#uncl\`.

Upstream is https://github.com/even-zero/uncl, version $version, MIT, also
published on crates.io.

The package builds the release tag with \`rustPlatform.buildRustPackage\`; the
crate's test suite runs in the sandbox during the build. The same
\`nix/package.nix\` lives in the upstream repository next to a flake, so
\`nix run github:even-zero/uncl\` builds this derivation; the two copies are kept
identical, and upstream CI fails if a hash, the lockfile or the version drifts
from the tag.

At runtime uncl shells out to \`xdg-open\` (clicking links) and to \`wl-copy\`,
\`xclip\` or \`xsel\` (clipboard); the wrapper puts those on its \`PATH\`, and
nothing runs until a link is clicked or the clipboard is used.

Files added:
- \`pkgs/by-name/un/uncl/package.nix\`
${maintainer_line}
\`\`\`console
\$ nix-build -A uncl
\$ ./result/bin/uncl --version
uncl $version
\`\`\`

## Things done

- [ ] Fits [CONTRIBUTING.md], [pkgs/README.md], [maintainers/README.md] and other READMEs.
- [ ] Follows the [automation/AI policy].
- Built on platform:
  - [ ] x86_64-linux
  - [ ] aarch64-linux
  - [ ] aarch64-darwin
- Tested, as applicable:
  - [ ] Basic functionality of all binary files, usually in \`./result/bin/\`.
  - [ ] Ran \`nixpkgs-review\` on this PR. See [nixpkgs-review usage].
  - [x] [Package tests] at \`passthru.tests\` — \`versionCheckHook\` runs \`uncl --version\` as part of every build.
  - [ ] [NixOS tests] in [nixos/tests].
  - [ ] Tests in [lib/tests] or [pkgs/test] for functions and "core" functionality.
- [Nixpkgs Release Notes]
  - [ ] Package update: when the change is major or breaking.
- [NixOS Release Notes]
  - [ ] Module addition: when adding a new NixOS module.
  - [ ] Module update: when the change is significant.

[Package tests]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/README.md#package-tests
[NixOS tests]: https://nixos.org/manual/nixos/unstable/index.html#sec-nixos-tests
[nixpkgs-review usage]: https://github.com/Mic92/nixpkgs-review#usage

[CONTRIBUTING.md]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md
[automation/AI policy]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md#automationai-policy
[maintainers/README.md]: https://github.com/NixOS/nixpkgs/blob/master/maintainers/README.md
[pkgs/README.md]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/README.md
[pkgs/test]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/test
[lib/tests]: https://github.com/NixOS/nixpkgs/blob/master/lib/tests
[nixos/tests]: https://github.com/NixOS/nixpkgs/blob/master/nixos/tests
[Nixpkgs Release Notes]: https://github.com/NixOS/nixpkgs/blob/master/doc/release-notes
[NixOS Release Notes]: https://github.com/NixOS/nixpkgs/blob/master/nixos/doc/manual/release-notes
EOF
