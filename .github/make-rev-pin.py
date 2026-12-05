import sys

rev, hash_, out = sys.argv[1:4]
src = open("nix/package.nix").read()
src = src.replace('  version = "0.1.16";', '  version = "unstable-2026-12-05";')
src = src.replace('    tag = "v${finalAttrs.version}";', f'    rev = "{rev}";')
start = src.index("    hash = ")
end = src.index('";', start) + 2
src = src[:start] + f'    hash = "{hash_}";' + src[end:]
open(out, "w").write(src)
