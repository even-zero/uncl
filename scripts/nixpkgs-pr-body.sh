#!/usr/bin/env bash
# Print a nixpkgs pull request body that matches the current checkout, so the
# package version, hash, and links in the text never drift from nix/package.nix.
#
#   scripts/nixpkgs-pr-body.sh > body.md
#
# The "Things done" section starts with the boxes unticked: they are a record of
# what *you* ran (nix build, nix run, nixpkgs-review), and only the person
# submitting the PR can tick them truthfully.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

version="$(sed -n 's/^  version = "\(.*\)";$/\1/p' nix/package.nix)"
src_hash="$(sed -n 's/^    hash = "\(sha256-[^"]*\)";$/\1/p' nix/package.nix)"
maintainer="${NIXPKGS_MAINTAINER:-}"

if [[ -z "$version" || -z "$src_hash" ]]; then
  echo "could not read version/hash from nix/package.nix" >&2
  exit 1
fi

cat <<EOF
uncl is a terminal "monoplexer": one floating terminal window that is toggled
with a single key, instead of a full multiplexer with sessions, panes, and a
config language. This adds it to nixpkgs so it can be installed from NixOS,
nix-darwin, or any nix profile.

Upstream: https://github.com/even-zero/uncl (version $version, MIT, also
published on crates.io)

The package is built from the release tag with \`rustPlatform.buildRustPackage\`;
cargo's test suite runs in the sandbox during the build and passes. A matching
\`nix/package.nix\` lives in the upstream repository together with a flake, so
\`nix run github:even-zero/uncl\` works too. Both files are kept identical by
\`scripts/prepare-nixpkgs-pr.sh\`, and \`scripts/check-nix.sh\` fails CI if the
source hash or version drifts from the tag.

Files added:
- \`pkgs/by-name/un/uncl/package.nix\`
${maintainer:+- \`maintainers/maintainer-list.nix\`: add \`$maintainer\` (separate commit, "maintainers: add $maintainer")}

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
  - [x] [Package tests] at \`passthru.tests\` — \`versionCheckHook\` runs \`uncl --version\` after install.
  - [ ] [NixOS tests] in [nixos/tests].
  - [ ] Tests in [lib/tests] or [pkgs/test] for functions and "core" functionality.
- [ ] Nixpkgs Release Notes
- [ ] NixOS Release Notes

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
EOF
