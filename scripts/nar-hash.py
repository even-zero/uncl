#!/usr/bin/env python3
"""NAR hash of a GitHub tarball, the way `fetchFromGitHub` computes it.

    scripts/nar-hash.py <tarball> [--keep-root]

`fetchFromGitHub` downloads `https://github.com/<owner>/<repo>/archive/<rev>.tar.gz`
and unpacks it through `fetchzip`, which strips one top-level directory when the
archive has exactly one (a tag tarball: `uncl-0.1.16/`). A commit archive has the
same single wrapper (`uncl-<sha>/`), so both spellings hash the same way; pass
`--keep-root` only to hash the wrapper directory itself, which is what a Nix build
of the unpacked archive without `stripRoot` would see. Nothing else in the
pipeline changes: names, modes (executable bit only), symlink targets and contents
are hashed exactly as `nix-store --dump` does.

Lives in the repository so the pinned `src.hash` can be re-derived on any machine
with Python 3 — no Nix installation needed for the arithmetic that CI checks.
"""
import base64
import hashlib
import sys
import tarfile


def s(x):
    if isinstance(x, str):
        x = x.encode()
    return len(x).to_bytes(8, "little") + x + b"\0" * ((8 - len(x) % 8) % 8)


def regular(exe, data):
    inner = s("type") + s("regular")
    if exe:
        inner += s("executable") + s(b"")
    inner += s("contents") + s(data)
    return s("(") + inner + s(")")


def directory(entries):
    inner = s("type") + s("directory")
    for name, node in entries:
        inner += s("entry") + s("(") + s("name") + s(name) + s("node") + node + s(")")
    return s("(") + inner + s(")")


def symlink(target):
    return s("(") + s("type") + s("symlink") + s("target") + s(target) + s(")")


def ser(item):
    if isinstance(item, dict):
        return directory([(k, ser(v)) for k, v in sorted(item.items())])
    kind, *rest = item
    if kind == "sym":
        return symlink(rest[0])
    return regular(rest[1], rest[0])


def tree_of(tarball):
    tree = {}
    with tarfile.open(tarball, "r:*") as tf:
        for m in tf.getmembers():
            parts = [p for p in m.name.split("/") if p not in ("", ".")]
            if not parts:
                continue
            d = tree
            for p in parts[:-1]:
                d = d.setdefault(p, {})
            last = parts[-1]
            if m.isdir():
                d.setdefault(last, {})
            elif m.issym():
                d[last] = ("sym", m.linkname)
            elif m.isfile():
                d[last] = ("file", tf.extractfile(m).read(), bool(m.mode & 0o111))
            else:
                sys.exit(f"unsupported member: {m.name}")
    return tree


def nar_hash(tarball, strip_root=True):
    tree = tree_of(tarball)
    tops = sorted(tree)
    if strip_root and len(tops) == 1 and isinstance(tree[tops[0]], dict):
        tree = tree[tops[0]]
    nar = s("nix-archive-1") + directory([(k, ser(v)) for k, v in sorted(tree.items())])
    return "sha256-" + base64.b64encode(hashlib.sha256(nar).digest()).decode()


def main(argv):
    if len(argv) < 2:
        sys.exit(f"usage: {argv[0]} <tarball> [--keep-root]")
    print(nar_hash(argv[1], strip_root="--keep-root" not in argv[2:]))


if __name__ == "__main__":
    main(sys.argv)
