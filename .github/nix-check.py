import json, os, sys, urllib.request
log = open("/tmp/nix.log", errors="replace").read() if os.path.exists("/tmp/nix.log") else ""
code = sys.argv[1] if len(sys.argv) > 1 else "0"
body = {"name": "nix-final-" + os.environ.get("LEG", "?"), "head_sha": os.environ["SHA"], "status": "completed",
        "conclusion": "success" if code == "0" else "failure",
        "output": {"title": f"final validation (exit {code})", "summary": "log", "text": log[-60000:]}}
req = urllib.request.Request(f"https://api.github.com/repos/{os.environ['GH_REPO']}/check-runs",
    data=json.dumps(body).encode(),
    headers={"Authorization": f"Bearer {os.environ['GH_TOKEN']}", "Accept": "application/vnd.github+json", "User-Agent": "uncl-ci"})
try:
    urllib.request.urlopen(req).read(); print("posted")
except Exception as err:
    print("could not post:", err)
