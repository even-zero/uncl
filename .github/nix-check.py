# Temporary, branch-scoped harness: runs the nix build on a free arm64 runner
# and posts the tail of its log as a check run, because the sandbox that wrote
# these files has no Nix and no way to read a runner's console.
import json, os, sys, urllib.request

log = ""
for path in ("/tmp/nix.log", "/tmp/nix-pin.log"):
    try:
        log += open(path, errors="replace").read() + "\n"
    except OSError:
        pass

code = sys.argv[1] if len(sys.argv) > 1 else "0"
body = {
    "name": "nix-build-log (" + os.environ.get("LEG", "?") + ")",
    "head_sha": os.environ["SHA"],
    "status": "completed",
    "conclusion": "success" if code == "0" else "failure",
    "output": {
        "title": f"nix build (exit {code})",
        "summary": "the tail of the nix build log",
        "text": log[-60000:] or "(no log)",
    },
}
req = urllib.request.Request(
    f"https://api.github.com/repos/{os.environ['GH_REPO']}/check-runs",
    data=json.dumps(body).encode(),
    headers={
        "Authorization": f"Bearer {os.environ['GH_TOKEN']}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "uncl-ci",
    },
)
try:
    urllib.request.urlopen(req).read()
    print("posted the nix build log")
except Exception as err:
    print("could not post the log:", err)
