import json, subprocess, sys, urllib.request, urllib.error, os, time

def token():
    out = subprocess.run(["git", "credential", "fill"], input="protocol=https\nhost=github.com\n\n",
                         capture_output=True, text=True, cwd=os.path.dirname(os.path.abspath(__file__)))
    for line in out.stdout.splitlines():
        if line.startswith("password="):
            return line.split("=", 1)[1]
    raise SystemExit("no token")

TOKEN = token()
REPO = "yaomeiqing/112"

def api(method, path, payload=None, raw=False):
    url = f"https://api.github.com{path}" if path.startswith("/") else path
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {TOKEN}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "berrychic-ci",
        **({"Content-Type": "application/json"} if data else {}),
    })
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            body = r.read()
    except urllib.error.HTTPError as e:
        body = e.read()
        print(f"[HTTP {e.code}] {method} {path}\n{body[:800].decode('utf-8','replace')}")
        raise
    if raw:
        return body
    return json.loads(body) if body else {}

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "dispatch":
        api("POST", f"/repos/{REPO}/actions/workflows/ios-ipa.yml/dispatches",
            {"ref": "main", "inputs": {"export_method": "ad-hoc"}})
        print("dispatched")
        time.sleep(8)
        runs = api("GET", f"/repos/{REPO}/actions/runs?per_page=3")["workflow_runs"]
        for r in runs:
            print(r["id"], r["name"], r["status"], r["conclusion"], r["created_at"], r["head_sha"][:7])
    elif cmd == "runs":
        runs = api("GET", f"/repos/{REPO}/actions/runs?per_page=6")["workflow_runs"]
        for r in runs:
            print(r["id"], r["name"], r["status"], r["conclusion"], r["created_at"], r["head_sha"][:7])
    elif cmd == "job":
        rid = sys.argv[2]
        jobs = api("GET", f"/repos/{REPO}/actions/runs/{rid}/jobs")["jobs"]
        for j in jobs:
            print("JOB", j["name"], j["status"], j["conclusion"], "runner:", j.get("runner_name"), j.get("labels"))
            for s in j.get("steps", []):
                print("   -", s["number"], s["name"], s["status"], s["conclusion"])
    elif cmd == "log":
        rid = sys.argv[2]
        jobs = api("GET", f"/repos/{REPO}/actions/runs/{rid}/jobs")["jobs"]
        for j in jobs:
            print("==== JOB", j["name"], j["conclusion"])
            if j.get("logs_url"):
                try:
                    raw = api("GET", j["logs_url"], raw=True)
                    text = raw.decode("utf-8", "replace")
                    sys.stdout.write(text[-40000:])
                except Exception as e:
                    print("log fetch failed", e)
    elif cmd == "artifacts":
        rid = sys.argv[2]
        arts = api("GET", f"/repos/{REPO}/actions/runs/{rid}/artifacts")["artifacts"]
        for a in arts:
            print(a["name"], a["size_in_bytes"], a["id"], a["archive_download_url"])
    elif cmd == "download":
        rid, aid, out = sys.argv[2], sys.argv[3], sys.argv[4]
        raw = api("GET", f"/repos/{REPO}/actions/artifacts/{aid}/zip", raw=True)
        open(out, "wb").write(raw)
        print("saved", out, len(raw))
