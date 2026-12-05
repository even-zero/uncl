# NAR v1 sha256 of a git-style tar archive, the hash `fetchTarball` uses.
# Temporary helper for the branch harness; scripts/check-nix.sh carries the
# permanent copy (validated against two published nixpkgs hashes).
import base64, hashlib, sys, tarfile

def s(x):
    if isinstance(x, str):
        x = x.encode()
    return len(x).to_bytes(8, "little") + x + b"\x00" * ((8 - len(x) % 8) % 8)

def regular(exe, data):
    inner = s("type") + s("regular")
    if exe:
        inner += s("executable") + s("")
    return s("(") + inner + s("contents") + s(data) + s(")")

def directory(entries):
    inner = s("type") + s("directory")
    for n, node in entries:
        inner += s("entry") + s("(") + s("name") + s(n) + s("node") + node + s(")")
    return s("(") + inner + s(")")

def symlink(t):
    return s("(") + s("type") + s("symlink") + s("target") + s(t) + s(")")

tree = {}
strip_root = len(sys.argv) > 2 and sys.argv[2] == "--strip-root"
with tarfile.open(sys.argv[1]) as tf:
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

if strip_root:
    tops = sorted(tree)
    if len(tops) == 1 and isinstance(tree[tops[0]], dict):
        tree = tree[tops[0]]

def ser(item):
    if isinstance(item, dict):
        return directory([(k, ser(v)) for k, v in sorted(item.items())])
    kind, *rest = item
    if kind == "sym":
        return symlink(rest[0])
    return regular(rest[1], rest[0])

nar = s("nix-archive-1") + directory([(k, ser(v)) for k, v in sorted(tree.items())])
print("sri:    sha256-" + base64.b64encode(hashlib.sha256(nar).digest()).decode())
