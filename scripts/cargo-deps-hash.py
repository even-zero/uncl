#!/usr/bin/env python3
"""The `cargoHash` of nix/package.nix, computed from Cargo.lock and the crates.

    scripts/cargo-deps-hash.py <Cargo.lock> [--cache DIR]

`cargoHash` is the hash of what `buildRustPackage` vendors before it builds, and
Nix needs the hash *before* it runs anything. A wrong one fails a nixpkgs review
in a sandbox; this computes the same value here, from the lockfile, so a pin
that drifted (Cargo.lock moved, a dependency update) is caught in CI in seconds.

How the value is made (nixpkgs `fetch-cargo-vendor-util.py`, as of 2025-12):

1. a *staging* directory of downloaded `.crate` tarballs, one per registry
   dependency, at `tarballs/<crate>-<version>.tar.gz`, plus a copy of
   `Cargo.lock` at its root. Every tarball is pinned by the `checksum` in the
   lockfile, so the staging tree is a fixed-output derivation named after the
   derivation (the `name` argument of `fetchCargoVendor`).
2. `cargo vendor` over that staging tree, then the result is what `cargoHash`
   hashes: the vendor directory, recursively.

So the digest below is one NAR over that *staging* tree, rendered the way an
SRI attribute spells it. It needs the crate tarballs themselves — their bytes
are part of the hash — but no Nix and no cargo. Git dependencies cannot be
expressed from a lockfile checksum; the script refuses them and a real Nix
build is the only answer.

`--cache DIR` keeps the downloaded tarballs in DIR between runs (the second
call then needs no network). The crate bytes are content-addressed, so a stale
cache cannot produce the wrong hash — only a stale one for a moved Cargo.lock,
which is a hash mismatch anyway.
"""
import base64
import hashlib
import os
import sys
import tomllib
import urllib.request

CRATES_IO = "https://static.crates.io/crates"
# crates.io's registry index, the only registry this lockfile can name today
REGISTRIES = {
    "registry+https://github.com/rust-lang/crates.io-index": CRATES_IO,
    "sparse+https://index.crates.io/": CRATES_IO,
}


def s(x):
    if isinstance(x, str):
        x = x.encode()
    return len(x).to_bytes(8, "little") + x + b"\0" * ((8 - len(x) % 8) % 8)


def regular(exe, data):
    inner = s("type") + s("regular")
    if exe:
        inner += s("executable") + s(b"")
    return s("(") + inner + s("contents") + s(data) + s(")")


def directory(entries):
    inner = s("type") + s("directory")
    for name, node in entries:
        inner += s("entry") + s("(") + s("name") + s(name) + s("node") + node + s(")")
    return s("(") + inner + s(")")


def nar_of_tree(tree):
    """NAR serialisation of a {name: dict | ("file", bytes, executable)} tree."""
    return s("nix-archive-1") + directory([(k, nar_of_node(k, v)) for k, v in sorted(tree.items())])


def nar_of_node(name, item):
    if isinstance(item, dict):
        return directory([(k, nar_of_node(k, v)) for k, v in sorted(item.items())])
    _, data, exe = item
    return regular(exe, data)


def download(url, dest):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + ".part"
    try:
        with urllib.request.urlopen(url) as r, open(tmp, "wb") as f:
            while chunk := r.read(1 << 20):
                f.write(chunk)
    except OSError as err:
        sys.exit(f"cargo-deps-hash: could not download {url}: {err}")
    os.replace(tmp, dest)


def crate_tarball(name, version, checksum, cache):
    """The `.crate` bytes, cached under <cache>/tarballs/<name>-<version>.tar.gz."""
    dest = os.path.join(cache, "tarballs", f"{name}-{version}.tar.gz")
    if not os.path.exists(dest):
        url = f"{CRATES_IO}/{name}/{version}/download"
        print(f"cargo-deps-hash: fetching {name} {version}", file=sys.stderr)
        download(url, dest)
    with open(dest, "rb") as f:
        data = f.read()
    got = hashlib.sha256(data).hexdigest()
    if got != checksum:
        sys.exit(f"cargo-deps-hash: {name} {version} has sha256 {got}, lockfile says {checksum}")
    return data


def main(argv):
    if len(argv) < 2:
        sys.exit(f"usage: {argv[0]} <Cargo.lock> [--cache DIR]")
    lockfile = argv[1]
    # Default cache: $XDG_CACHE_HOME/uncl-crates — the same path
    # scripts/check-nix.sh looks at to decide whether a re-hash is cheap.
    cache = (
        argv[argv.index("--cache") + 1]
        if "--cache" in argv
        else os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "uncl-crates")
    )

    with open(lockfile, "rb") as f:
        lock = tomllib.load(f)

    staging = {}
    with open(lockfile, "rb") as f:
        # byte-identical copy: `shutil.copy` of the lockfile, as the fetcher does
        staging["Cargo.lock"] = ("file", f.read(), False)

    tarballs = {}
    for pkg in lock["package"]:
        source = pkg.get("source", "")
        if source.startswith("git"):
            sys.exit(
                f"cargo-deps-hash: {pkg['name']} {pkg['version']} comes from git; "
                "a real Nix build is the only source for its outputHashes and cargoHash"
            )
        if source not in REGISTRIES:
            sys.exit(f"cargo-deps-hash: unsupported source `{source}`")
        if "checksum" not in pkg:
            sys.exit(f"cargo-deps-hash: {pkg['name']} {pkg['version']} has no checksum")
        tarballs[f"{pkg['name']}-{pkg['version']}.tar.gz"] = crate_tarball(
            pkg["name"], pkg["version"], pkg["checksum"], cache
        )

    # Every crates-io crate keeps its historical flat `tarballs/<crate>-<version>.tar.gz`
    # path (source index 0), which is what Nix hashes here. A crate from another
    # registry would need `tarballs/registry-<n>/`; this script does not model
    # that (no lockfile has had one, and the registry check above exits first if
    # one appears, since only the two crates-io spellings are in REGISTRIES).
    #
    # The value a Nix build of THIS lockfile produced
    # (`sha256-tB0y1i+f9J2FRr48gITI2VH5yD9HOutroOU+38yadco=`) is the nix/package.nix
    # pin, and this script reproduces it byte for byte when the tarballs are in
    # the cache — that is its regression test.
    staging["tarballs"] = {k: ("file", v, False) for k, v in tarballs.items()}

    nar = nar_of_tree(staging)
    inner = hashlib.sha256(nar).digest()

    # The pinned value is the NAR digest as Nix's SRI spelling renders it
    # (base64), not the older name-tagged sha256 output hash — and definitely
    # not that digest in hex, which is what a build reports in an error and
    # what a person is tempted to paste into an attribute (it is rejected:
    # "invalid SRI hash ... length 48 != expected length 32").
    print("sha256-" + base64.b64encode(inner).decode())


if __name__ == "__main__":
    main(sys.argv)
