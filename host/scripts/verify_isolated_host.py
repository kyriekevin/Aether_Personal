#!/usr/bin/env python3
"""PA-23 isolated Persona host verification (AC1-AC5).

Uses ONLY:
  - a temporary root under /private/tmp (HOME, PERSONA_HOME, TMPDIR, Postgres cluster, Chrome profile)
  - synthetic Spaces data (two records in an allowed category, one in a forbidden category)
  - loopback ports
  - a temporary copy of the installed Spaces binary (read-only copy; hash verified)
  - headless Chrome with --use-mock-keychain --password-store=basic --no-proxy-server

It never writes to ~/.persona, never runs persona-hub setup/switch/upgrade/pair, and never reads
real Spaces data. Every Chrome process it starts uses the temporary profile; cleanup kills only
processes whose command line names that profile and verifies none remain.
"""
import argparse
import hashlib
import json
import os
import pathlib
import pwd
import re
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent


def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def real_user_home() -> pathlib.Path:
    try:
        pw_dir = pwd.getpwuid(os.getuid()).pw_dir
        if pw_dir:
            return pathlib.Path(pw_dir)
    except KeyError:
        pass
    return pathlib.Path.home()


def parse_semver(name: str):
    parts = name.split(".")
    if len(parts) != 3:
        return None
    nums = []
    for part in parts:
        if not part or not part.isascii() or not part.isdigit():
            return None
        if len(part) > 1 and part[0] == "0":
            return None
        nums.append(int(part))
    return (nums[0], nums[1], nums[2])


def resolve_spaces_bin(explicit=None) -> str:
    if explicit is not None and str(explicit).strip():
        return str(pathlib.Path(str(explicit).strip()).expanduser().resolve())
    env_bin = os.environ.get("PERSONA_SPACES_BIN", "").strip()
    if env_bin:
        return str(pathlib.Path(env_bin).expanduser().resolve())
    root = real_user_home() / ".persona" / "extensions" / "installed" / "spaces"
    if not root.is_dir():
        raise FileNotFoundError(f"Installed Spaces directory not found: {root}")
    best = None
    for entry in root.iterdir():
        if not entry.is_dir():
            continue
        ver = parse_semver(entry.name)
        if ver is None:
            continue
        candidate = entry / "bin" / "spaces-darwin-arm64"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            if best is None or ver > best[0]:
                best = (ver, str(candidate.resolve()))
    if best is None:
        raise FileNotFoundError(f"No executable installed Spaces binary found under {root}")
    return best[1]


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Verify:
    def __init__(self, args):
        self.args = args
        self.root = pathlib.Path("/private/tmp") / ("pa23-verify-" + secrets.token_hex(6))
        self.hub_proc = None
        self.chrome_proc = None
        self.pg_port = None
        self.hub_port = None
        self.cdp_port = None
        self.token = None
        self.transcript = []
        self.results = {}
        self.hashes = {}
        self.checks = []

    # ---------- helpers ----------
    def clean_env(self):
        return {
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": str(self.root / "home"),
            "USER": os.environ.get("USER", "user"),
            "LANG": "en_US.UTF-8",
            "TZ": "UTC",
            "TMPDIR": str(self.root / "tmp"),
            "PERSONA_HOME": str(self.root / "persona"),
            "PERSONA_LOCAL_NODE": "0",
            "PERSONA_LANG": "en",
            "HTTP_PROXY": "http://127.0.0.1:9",
            "HTTPS_PROXY": "http://127.0.0.1:9",
            "NO_PROXY": "127.0.0.1,localhost",
        }

    def redact(self, text: str) -> str:
        return text.replace(str(self.root), "<ISOLATED_TMP>").replace(str(pathlib.Path.home()), "<HOME>")

    def run_cmd(self, args, env=None, timeout=60, label=None, check=True):
        p = subprocess.run(args, capture_output=True, text=True, env=env or self.clean_env(),
                           cwd=str(self.root), timeout=timeout)
        entry = {
            "label": label or " ".join(pathlib.Path(a).name for a in args[:3]),
            "command": [self.redact(str(a)) for a in args],
            "exit_code": p.returncode,
            "stdout": self.redact(p.stdout),
            "stderr": self.redact(p.stderr),
        }
        self.transcript.append(entry)
        if check and p.returncode != 0:
            raise RuntimeError(f"command failed ({label}): {entry['command']} rc={p.returncode}\n{p.stdout}\n{p.stderr}")
        return p

    def cli(self, args, label=None, check=True):
        return self.run_cmd([str(self.args.personad_bin), "extension"] + args, label=label, check=check)

    def api(self, method, path, body=None, headers=None):
        url = f"http://127.0.0.1:{self.hub_port}{path}"
        hdrs = headers if headers is not None else self.web_headers()
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            hdrs = dict(hdrs)
            hdrs["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=hdrs, method=method)
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read().decode("utf-8", "replace")
                return r.status, (json.loads(raw) if raw.strip() else None), raw
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", "replace")
            try:
                parsed = json.loads(raw)
            except Exception:
                parsed = None
            return e.code, parsed, raw

    def web_headers(self, token=None):
        return {
            "Authorization": "Bearer " + (token or self.token),
            "X-Persona-Client": "web/1",
            "X-Persona-Client-Instance": "pa23-host-verify",
            "X-Persona-Client-Protocol": "2",
            "X-Persona-Min-Hub-Protocol": "1",
            "X-Persona-Features": "elicitation,extension_operations,extension_auth,managers,extension_ui_stream_v1",
            "Accept-Language": "en",
        }

    def wait_for(self, predicate, timeout=30.0, interval=0.25, message="condition"):
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            try:
                value = predicate()
                if value:
                    return value
            except Exception as e:
                last = e
            time.sleep(interval)
        raise TimeoutError(f"timeout waiting for {message}: {last}")

    def check(self, name, condition, detail):
        ok = bool(condition)
        self.checks.append({"name": name, "ok": ok, "detail": detail})
        if not ok:
            raise AssertionError(f"{name}: {detail}")
        return True

    # ---------- setup ----------
    def setup(self):
        for sub in ("home", "persona", "tmp", "pgdata", "pgsock", "empty-update", "tools", "data", "ext-data", "pkg", "neighbor"):
            (self.root / sub).mkdir(parents=True, exist_ok=True)

        pg_bin = self.args.pg_bin
        if not pg_bin:
            for candidate in ("/opt/homebrew/opt/postgresql@18/bin", "/opt/homebrew/opt/postgresql@17/bin"):
                if pathlib.Path(candidate, "initdb").exists():
                    pg_bin = candidate
                    break
            if not pg_bin:
                initdb = shutil.which("initdb")
                if not initdb:
                    raise RuntimeError("initdb not found; pass --pg-bin")
                pg_bin = str(pathlib.Path(initdb).parent)
        self.pg_bin = pathlib.Path(pg_bin)
        self.pg_port = free_port()
        self.hub_port = free_port()
        self.cdp_port = free_port()
        self.token = secrets.token_hex(24)

        pg_env = {"PATH": "/usr/bin:/bin", "HOME": str(self.root / "home"), "TMPDIR": str(self.root / "tmp")}
        pg_log = open(self.root / "pg.log", "wb")
        self.run_cmd([str(self.pg_bin / "initdb"), "-D", str(self.root / "pgdata"), "-U", "persona",
                      "--auth=trust", "-E", "UTF8", "--no-locale"], env=pg_env, label="initdb", timeout=60)
        p = subprocess.run([str(self.pg_bin / "pg_ctl"), "-D", str(self.root / "pgdata"),
                            "-l", str(self.root / "pg.log"),
                            "-o", f"-h 127.0.0.1 -p {self.pg_port} -k {self.root / 'pgsock'}",
                            "-w", "start"], capture_output=True, text=True)
        if p.returncode != 0:
            raise RuntimeError("postgres start failed: " + p.stderr + pg_log.name)
        self.run_cmd([str(self.pg_bin / "createdb"), "-h", "127.0.0.1", "-p", str(self.pg_port),
                      "-U", "persona", "persona"], label="createdb")

        hub_config = {
            "listen": f"127.0.0.1:{self.hub_port}",
            "public_url": f"http://127.0.0.1:{self.hub_port}",
            "token": self.token,
            "database_url": f"postgres://persona@127.0.0.1:{self.pg_port}/persona?sslmode=disable",
            "machines": [],
            "assistant": {"mode": "child"},
            "admin": {"access": "loopback"},
            "mesh": {"discovery": False},
            "node_packages": {"url": "off"},
            "update": {"url": "file://" + str(self.root / "empty-update")},
            "initial_locale": "en",
        }
        hub_json = self.root / "persona" / "hub.json"
        hub_json.write_text(json.dumps(hub_config, indent=2) + "\n")
        os.chmod(hub_json, 0o600)

        hub_log = open(self.root / "hub.log", "wb")
        self.hub_proc = subprocess.Popen(
            [str(self.args.personad_bin), "hub"],
            env=self.clean_env(), cwd=str(self.root), stdin=subprocess.DEVNULL,
            stdout=hub_log, stderr=subprocess.STDOUT, start_new_session=True,
        )
        def healthy():
            st, _, _ = self.api("GET", "/api/v1/health", headers={})
            return st == 200
        self.wait_for(healthy, timeout=60, message="isolated hub health")
        def manager_ready():
            st, _, _ = self.api("GET", "/api/v1/extensions/-/ui")
            return st == 200
        self.wait_for(manager_ready, timeout=60, message="isolated built-in manager")
        st, health, _ = self.api("GET", "/api/v1/health", headers={})
        self.results["host"] = {
            "build": health.get("build"),
            "channel": health.get("channel"),
            "commit": health.get("commit"),
            "features_subset": [f for f in health.get("features", []) if "extension" in f or "ui" in f or "slot" in f],
        }
        self.check("gate/host", health.get("build") is not None and "extension_ui_slots" in health.get("features", []),
                   "isolated Persona hub health/features include extension_ui_slots")

    def prepare_fixture(self):
        fixture = json.loads((SCRIPT_DIR / "synthetic_spaces_fixture.json").read_text(encoding="utf-8"))
        data_dir = self.root / "data"
        fixture_file = data_dir / "spaces.json"
        fixture_file.write_bytes(json.dumps(fixture, ensure_ascii=False, sort_keys=True).encode("utf-8"))
        self.fixture_file = fixture_file
        self.hashes["synthetic_spaces_json_before"] = sha256_file(fixture_file)

        spaces_src = pathlib.Path(self.args.spaces_bin)
        spaces_dst = self.root / "tools" / "spaces-darwin-arm64"
        shutil.copy2(spaces_src, spaces_dst)
        os.chmod(spaces_dst, 0o755)
        self.spaces_copy = spaces_dst
        src_hash = sha256_file(spaces_src)
        dst_hash = sha256_file(spaces_dst)
        self.hashes["spaces_binary_source_sha256"] = src_hash
        self.hashes["spaces_binary_copy_sha256"] = dst_hash
        self.check("fixture/spaces-copy", src_hash == dst_hash, "temporary Spaces binary copy matches installed binary hash")

    def prepare_packages(self):
        ext_src = pathlib.Path(self.args.extension_dir)
        manifest = ext_src / "persona-extension.json"
        self.check("extension/manifest", manifest.is_file(), f"manifest exists at {manifest}")
        ext_bin = ext_src / "bin" / "personal-summary-darwin-arm64"
        self.check("extension/binary", ext_bin.is_file() and os.access(ext_bin, os.X_OK),
                   f"extension runtime binary exists and is executable at {ext_bin}")
        pkg = self.root / "pkg"
        for sub in ("bin",):
            (pkg / sub).mkdir(parents=True, exist_ok=True)
        shutil.copy2(manifest, pkg / "persona-extension.json")
        shutil.copy2(ext_bin, pkg / "bin" / "personal-summary-darwin-arm64")
        os.chmod(pkg / "bin" / "personal-summary-darwin-arm64", 0o755)
        self.pkg_dir = pkg

        neighbor = self.root / "neighbor"
        (neighbor / "bin").mkdir(parents=True, exist_ok=True)
        (neighbor / "persona-extension.json").write_text(json.dumps({
            "manifest_version": 1,
            "id": "pa23-neighbor",
            "name": "PA23 Neighbor",
            "version": "0.1.0",
            "description": "Synthetic neighbor extension for PA-23 isolation checks.",
            "engines": {"extension_protocol": 1},
            "runtime": {"command": {"darwin-arm64": "bin/pa23-neighbor"}},
            "contributes": {"ui": [
                {"id": "main", "title": "Neighbor", "placement": "nav_page", "icon": "doc"},
                {"id": "card", "title": "Neighbor Card", "placement": "overview_card", "opens": "main"}
            ]},
        }, indent=2) + "\n")
        script = neighbor / "bin" / "pa23-neighbor"
        script.write_text("""#!/usr/bin/python3
import json, sys
MANIFEST = json.load(open(__file__.rsplit('/', 2)[0] + '/persona-extension.json'))
def send(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\\n"); sys.stdout.flush()
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    msg = json.loads(line)
    m, mid, params = msg.get("method", ""), msg.get("id"), msg.get("params") or {}
    if m == "initialize":
        send({"id": mid, "result": {"protocol": 1, "id": MANIFEST["id"], "version": MANIFEST["version"]}})
    elif m == "manifest":
        send({"id": mid, "result": MANIFEST})
    elif m == "ping":
        send({"id": mid, "result": {}})
    elif m == "ui.render":
        send({"id": mid, "result": {"sections": [{"title": "Neighbor Card", "items": [{"type": "text", "text": "neighbor ready"}]}]}})
    elif m == "ui.action":
        send({"id": mid, "result": {}})
    else:
        send({"id": mid, "error": {"code": "unknown_method", "message": "unknown"}})
""")
        os.chmod(script, 0o755)
        self.neighbor_dir = neighbor

    def wait_running(self, timeout=40.0):
        def ready():
            st, data, _ = self.api("GET", "/api/v1/extensions/personal-summary/-/")
            if st != 200 or not isinstance(data, dict):
                return False
            sandbox = data.get("sandbox") or {}
            return (data.get("enabled") is True and data.get("status") == "running"
                    and not data.get("error") and sandbox.get("active") is False)
        self.wait_for(ready, timeout=timeout, message="personal-summary running unsandboxed")

    def install_extension(self):
        self.cli(["install", str(self.neighbor_dir), "--yes"], label="install-neighbor")
        self.cli(["install", str(self.pkg_dir), "--yes"], label="install-personal-summary")
        bridge = pathlib.Path(self.args.bridge_bin)
        self.check("extension/bridge", bridge.is_file() and os.access(bridge, os.X_OK),
                   f"pa-bridge exists at {bridge}")
        self.cli([
            "config", "personal-summary",
            f"bridge_path={bridge}",
            f"spaces_bin={self.spaces_copy}",
            f"data_dir={self.root / 'data'}",
            "allow=s1:expense",
        ], label="config-personal-summary")

        def running_details():
            st, data, _ = self.api("GET", "/api/v1/extensions/personal-summary/-/")
            if st != 200 or not isinstance(data, dict):
                return None
            if data.get("enabled") is True and data.get("status") == "running" and not data.get("error"):
                return data
            return None
        default_details = self.wait_for(running_details, timeout=40, message="personal-summary running before sandbox switch")
        self.results["sandbox_default"] = default_details.get("sandbox")
        st, default_card = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
        default_view = (default_card or {}).get("view", {})
        default_text = self.view_text(default_view)
        self.check("sandbox/stock-config-unavailable",
                   st == 200 and self.view_values(default_view) == []
                   and ("暂不可用" in default_text or "未授权" in default_text),
                   f"stock sandbox config yields unavailable/stale without counts: status={st} values={self.view_values(default_view)} text={default_text[:160]}")

        # Non-default owner switch: the stock macOS extension sandbox denies the PA-02 bridge's
        # Swift temporary directory (/var/folders, which Foundation uses regardless of TMPDIR).
        self.cli(["sandbox", "personal-summary", "off"], label="sandbox-off-personal-summary")
        self.results["sandbox_note"] = (
            "stock macOS extension sandbox yields unavailable/stale because pa-bridge temp handling is denied; "
            "non-default owner switch `personad extension sandbox personal-summary off` is required until bridge temp handling changes"
        )
        self.wait_running()

        def ready():
            st, data, _ = self.api("GET", "/api/v1/extensions/-/ui")
            if st != 200:
                return False
            ui = (data or {}).get("ui", [])
            ids = {(u.get("extension"), u.get("id"), u.get("placement")) for u in ui}
            if not (("personal-summary", "summary-card", "overview_card") in ids
                    and ("personal-summary", "summary", "extension_page") in ids
                    and any(u.get("extension") == "pa23-neighbor" for u in ui)):
                return False
            self.results["ui_list_installed"] = data
            return True
        self.wait_for(ready, timeout=30, message="installed extension UI contributions")
        installed_ui = self.results.get("ui_list_installed", {}).get("ui", [])
        personal_nav = [u for u in installed_ui if u.get("extension") == "personal-summary" and u.get("placement") == "nav_page"]
        self.check("extension/no-nav-page", personal_nav == [],
                   f"personal-summary must not contribute host navigation entries: {personal_nav}")
        personal_page = [u for u in installed_ui if u.get("extension") == "personal-summary" and u.get("id") == "summary"]
        self.check("extension/extension-page", len(personal_page) == 1 and personal_page[0].get("placement") == "extension_page",
                   f"summary page contribution placement: {personal_page}")

    # ---------- browser ----------
    def start_chrome(self):
        chrome = pathlib.Path(self.args.chrome_bin)
        if not chrome.is_file():
            raise RuntimeError(f"Chrome not found at {chrome}")
        profile = self.root / "chrome-profile"
        profile.mkdir(parents=True, exist_ok=True)
        env = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": str(self.root / "home"),
            "USER": os.environ.get("USER", "user"),
            "TMPDIR": str(self.root / "tmp"),
            "LANG": "en_US.UTF-8",
            "TZ": "UTC",
        }
        log = open(self.root / "chrome.log", "wb")
        # Required flags: temporary profile, mock keychain, basic password store, no system proxy.
        cmd = [
            str(chrome), "--headless=new", "--no-sandbox", "--no-proxy-server",
            "--use-mock-keychain", "--password-store=basic",
            f"--remote-debugging-port={self.cdp_port}", "--remote-allow-origins=*",
            "--remote-debugging-address=127.0.0.1", f"--user-data-dir={profile}",
            "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
            "--disable-component-update", "--disable-sync", "--disable-extensions", "--disable-gpu",
            "--window-size=1280,900", "about:blank",
        ]
        self.chrome_profile = profile
        self.chrome_proc = subprocess.Popen(cmd, env=env, cwd=str(self.root), stdin=subprocess.DEVNULL,
                                            stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        self.transcript.append({
            "label": "chrome-start",
            "command": [self.redact(c) for c in cmd],
            "note": "uses --use-mock-keychain --password-store=basic --no-proxy-server with a temporary profile",
        })
        def version():
            req = urllib.request.Request(f"http://127.0.0.1:{self.cdp_port}/json/version")
            with urllib.request.urlopen(req, timeout=2) as r:
                return json.loads(r.read().decode())
        self.wait_for(version, timeout=20, interval=0.3, message="Chrome CDP")
        v = version()
        self.results["chrome"] = {"browser": v.get("Browser"), "user_agent": v.get("User-Agent")}

    def browser(self, steps, label):
        steps_path = self.root / f"steps-{label}.json"
        steps_path.write_text(json.dumps(steps, indent=2))
        node = self.args.node_bin or shutil.which("node") or "/opt/homebrew/bin/node"
        env = {
            "PATH": str(pathlib.Path(node).parent) + ":/usr/bin:/bin",
            "HOME": str(self.root / "home"),
            "TMPDIR": str(self.root / "tmp"),
            "LANG": "en_US.UTF-8",
            "TZ": "UTC",
        }
        p = subprocess.run([node, str(SCRIPT_DIR / "cdp_driver.mjs"), str(self.cdp_port), str(steps_path)],
                           capture_output=True, text=True, env=env, cwd=str(self.root), timeout=180)
        entry = {"label": f"browser-{label}",
                 "steps": json.loads(self.redact(json.dumps(steps))),
                 "exit_code": p.returncode,
                 "stderr": self.redact(p.stderr)[-2000:]}
        try:
            out = json.loads(p.stdout)
            entry["results"] = out.get("results", [])
            entry["href"] = out.get("href")
            entry["text_excerpt"] = (out.get("text") or "")[:3000]
        except Exception:
            out = {"failed": True, "raw_stdout": p.stdout[:2000]}
            entry["raw_stdout"] = self.redact(p.stdout)[:2000]
        self.transcript.append(entry)
        if p.returncode != 0:
            raise RuntimeError(f"browser step {label} failed: {entry.get('stderr', '')}\n{json.dumps(out)[:1500]}")
        return out

    def overview_url(self):
        return f"http://127.0.0.1:{self.hub_port}/overview?token={self.token}"

    # ---------- API render helpers ----------
    def render(self, contribution, context):
        st, data, raw = self.api("POST", f"/api/v1/extensions/personal-summary/-/ui/{contribution}", {"context": context})
        self.transcript.append({"label": f"render-{contribution}", "status": st, "body": data})
        return st, data

    def view_values(self, view):
        values = []
        for section in view.get("sections", []):
            for item in section.get("items", []):
                if isinstance(item.get("value"), str):
                    values.append(item["value"])
                for stat in item.get("stats", []):
                    if isinstance(stat.get("value"), str):
                        values.append(stat["value"])
        return values

    def view_text(self, view):
        parts = [view.get("title", "")]
        for section in view.get("sections", []):
            parts.append(section.get("title", ""))
            for item in section.get("items", []):
                for key in ("text", "title", "subtitle", "value", "detail"):
                    if isinstance(item.get(key), str):
                        parts.append(item[key])
                for stat in item.get("stats", []):
                    for key in ("label", "value", "detail"):
                        if isinstance(stat.get(key), str):
                            parts.append(stat[key])
        return " | ".join(p for p in parts if p)

    def find_friendly_time(self, text):
        m = re.search(r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}（Asia/Shanghai）", text)
        return m.group(0) if m else None

    def has_raw_iso_time(self, text):
        return re.search(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}", text) is not None

    def has_standalone_token(self, text, token):
        return token in text.split()

    def overview_steps(self, wait_text=None, screenshot=None, extra=None, expect_card=True):
        steps = [{"op": "navigate", "url": self.overview_url(), "waitMs": 2500}]
        if expect_card:
            steps.append({"op": "waitOverviewCard", "cardText": "Personal 摘要", "cardHref": "/extension/personal-summary", "timeoutMs": 20000})
        if wait_text:
            steps.append({"op": "waitText", "text": wait_text, "timeoutMs": 10000})
        if screenshot:
            steps.append({"op": "screenshot", "path": str(self.root / screenshot)})
        if extra:
            steps.extend(extra)
        return steps

    # ---------- scenarios ----------
    def scenario_ac1(self):
        st, ui, _ = self.api("GET", "/api/v1/extensions/-/ui")
        self.check("AC1/ui-list", st == 200 and any(
            u.get("extension") == "personal-summary" and u.get("id") == "summary-card" and u.get("placement") == "overview_card"
            for u in ui.get("ui", [])), "overview_card contribution listed")
        st, card_data = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
        self.check("AC1/api-card-status", st == 200, f"render card status {st}")
        card_view = card_data.get("view", {})
        card_text_api = self.view_text(card_view)
        friendly_time = self.find_friendly_time(card_text_api)
        self.fresh_friendly_time = friendly_time
        self.check("AC1/api-card-count", self.view_values(card_view) == ["2"],
                   f"card values {self.view_values(card_view)}")
        self.check("AC1/api-card-time", friendly_time is not None and not self.has_raw_iso_time(card_text_api),
                   f"card shows friendly observation time with timezone: {friendly_time}")
        self.check("AC1/api-card-permitted-only",
                   "隐私备忘" not in card_text_api and "DO_NOT_LEAK" not in card_text_api
                   and "s1:expense" not in card_text_api and "secret" not in card_text_api,
                   "card has no unpermitted category or technical identifiers")

        st, page_data = self.render("summary", {"platform": "web", "ui_version": 10})
        self.check("AC1/api-page-status", st == 200, f"render page status {st}")
        page_view = page_data.get("view", {})
        page_text = self.view_text(page_view)
        self.check("AC1/api-page-count", self.view_values(page_view) == ["2"], f"page values {self.view_values(page_view)}")
        self.check("AC1/api-page-permitted-only",
                   "隐私备忘" not in page_text and "secret" not in page_text and "s1:expense" not in page_text
                   and "DO_NOT_LEAK" not in page_text,
                   "page has only permitted summary without technical identifiers")
        self.check("AC1/api-page-time",
                   self.find_friendly_time(page_text) == friendly_time and not self.has_raw_iso_time(page_text),
                   "page shows friendly observation time with timezone")
        self.results["ac1_card_view"] = card_view
        self.results["ac1_page_view"] = page_view

        out = self.browser(self.overview_steps(wait_text="支出", screenshot="ac1-overview.png", extra=[
            {"op": "sidebarLinks", "name": "sidebar"},
            {"op": "readCardText", "cardHref": "/extension/personal-summary", "contains": "支出"},
            {"op": "clickCard", "cardHref": "/extension/personal-summary"},
            {"op": "waitUrl", "contains": "/extension/personal-summary", "timeoutMs": 10000},
            {"op": "waitText", "text": "只读摘要", "timeoutMs": 10000},
            {"op": "screenshot", "path": str(self.root / "ac1-page.png")},
        ]), "ac1")
        card_text_from_page = next((r.get("cardText") for r in out["results"] if r.get("op") == "readCardText"), "") or ""
        page_text_browser = out.get("text") or ""
        sidebar_rows = next((r.get("value") for r in out["results"] if r.get("op") == "sidebarLinks"), []) or []
        self.results["ac1_sidebar_links"] = sidebar_rows
        personal_nav_hits = [
            row for row in sidebar_rows
            if "Personal 摘要" in (row.get("text") or "") or "/extension/personal-summary" in (row.get("href") or "")
        ]
        self.check("AC1/no-host-nav-entry", personal_nav_hits == [],
                   f"host sidebar/nav has no Personal entry while the card is visible: {personal_nav_hits} (links seen: {len(sidebar_rows)})")
        self.check("AC1/browser-card",
                   "支出" in card_text_from_page
                   and self.has_standalone_token(card_text_from_page, "2")
                   and self.find_friendly_time(card_text_from_page) is not None
                   and not self.has_raw_iso_time(card_text_from_page),
                   f"overview card text: {card_text_from_page[:240]}")
        self.check("AC1/browser-card-permitted-only",
                   "隐私备忘" not in card_text_from_page and "DO_NOT_LEAK" not in card_text_from_page,
                   "overview card hides unpermitted category")
        self.check("AC1/browser-open",
                   "/extension/personal-summary" in out.get("href", "") and "只读摘要" in page_text_browser
                   and "支出" in page_text_browser
                   and self.has_standalone_token(page_text_browser, "2")
                   and self.find_friendly_time(page_text_browser) is not None
                   and not self.has_raw_iso_time(page_text_browser),
                   f"card opened page: {out.get('href')}")
        self.check("AC1/browser-page-permitted-only",
                   "隐私备忘" not in page_text_browser and "DO_NOT_LEAK" not in page_text_browser
                   and "s1:expense" not in page_text_browser and "secret" not in page_text_browser,
                   "opened page shows only permitted summary without technical identifiers")
        self.results["ac1_browser"] = {"href": out.get("href"), "card_text": card_text_from_page[:600],
                                       "page_text_excerpt": page_text_browser[:1200]}

    def scenario_ac2(self):
        # Warm cache immediately before disconnect and remember the observation time shown then.
        st, pre_card = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
        pre_view = pre_card.get("view", {})
        fresh_time = self.find_friendly_time(self.view_text(pre_view))
        self.check("AC2/pre-disconnect-fresh",
                   st == 200 and self.view_values(pre_view) == ["2"] and fresh_time is not None,
                   f"fresh card before disconnect: values={self.view_values(pre_view)} time={fresh_time}")

        # Disconnected: move Spaces binary away after a cached summary.
        hidden = self.root / "tools" / "spaces-hidden"
        os.replace(self.spaces_copy, hidden)
        try:
            st, card_data = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
            view = card_data.get("view", {})
            text = self.view_text(view)
            self.check("AC2/disconnected-stale-status", st == 200, f"render status {st}")
            self.check("AC2/disconnected-stale-old-value",
                       self.view_values(view) == ["2"]
                       and fresh_time in text
                       and "暂不可用" in text and not self.has_raw_iso_time(text),
                       f"stale card values {self.view_values(view)} text {text[:200]}")
            self.results["ac2_stale_view"] = view

            out = self.browser(self.overview_steps(wait_text="暂不可用", screenshot="ac2-stale-card.png", extra=[
                {"op": "readCardText", "cardHref": "/extension/personal-summary", "contains": "暂不可用"},
            ]), "ac2-stale")
            card_text = next((r.get("cardText") for r in out["results"] if r.get("op") == "readCardText"), "") or ""
            self.check("AC2/browser-stale",
                       "暂不可用" in card_text
                       and self.has_standalone_token(card_text, "2")
                       and fresh_time in card_text
                       and not self.has_raw_iso_time(card_text),
                       f"browser stale card: {card_text[:240]}")
            self.results["ac2_browser_stale_text"] = card_text[:600]
        finally:
            os.replace(hidden, self.spaces_copy)

        # Restore fresh state through the user's refresh action (not a plain re-render).
        st, refresh_data, _ = self.api("POST", "/api/v1/extensions/personal-summary/-/ui/summary-card", {
            "context": {"platform": "web", "ui_version": 10, "size": "compact"},
            "action": "refresh",
        })
        self.transcript.append({"label": "action-refresh-card", "status": st, "body": refresh_data})
        refresh_view = refresh_data.get("view", {}) if isinstance(refresh_data, dict) else {}
        refresh_text = self.view_text(refresh_view)
        self.check("AC2/refresh-action-rereads",
                   st == 200 and self.view_values(refresh_view) == ["2"] and "暂不可用" not in refresh_text,
                   f"refresh action re-reads bridge and returns a fresh view: status={st} values={self.view_values(refresh_view)}")
        st, card_data = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
        self.check("AC2/restored-fresh",
                   self.view_values(card_data.get("view", {})) == ["2"] and "暂不可用" not in self.view_text(card_data.get("view", {})),
                   "fresh summary restored after reconnecting")

        # Permission denied after a cached summary: chmod 000 data file.
        os.chmod(self.fixture_file, 0o000)
        try:
            st, card_data = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
            view = card_data.get("view", {})
            text = self.view_text(view)
            self.check("AC2/denied-no-number",
                       st == 200 and self.view_values(view) == []
                       and "支出" not in text and "隐私备忘" not in text
                       and self.find_friendly_time(text) is None and not self.has_raw_iso_time(text)
                       and not self.has_standalone_token(text, "2") and not self.has_standalone_token(text, "1")
                       and "未授权" in text,
                       f"denied card values {self.view_values(view)} text {text[:200]}")
            st, page_data = self.render("summary", {"platform": "web", "ui_version": 10})
            page_view = page_data.get("view", {})
            page_text = self.view_text(page_view)
            self.check("AC2/denied-page-no-number",
                       st == 200 and self.view_values(page_view) == []
                       and "支出" not in page_text and "隐私备忘" not in page_text and "secret" not in page_text
                       and self.find_friendly_time(page_text) is None and not self.has_raw_iso_time(page_text)
                       and "未授权" in page_text,
                       f"denied page values {self.view_values(page_view)} text {page_text[:200]}")
            self.results["ac2_denied_card_view"] = view

            out = self.browser(self.overview_steps(wait_text="未授权", screenshot="ac2-denied-card.png", extra=[
                {"op": "readCardText", "cardHref": "/extension/personal-summary", "contains": "未授权"},
            ]), "ac2-denied")
            card_text = next((r.get("cardText") for r in out["results"] if r.get("op") == "readCardText"), "") or ""
            self.check("AC2/browser-denied-no-number",
                       "未授权" in card_text
                       and not self.has_standalone_token(card_text, "2")
                       and not self.has_standalone_token(card_text, "1")
                       and "支出" not in card_text and "隐私备忘" not in card_text
                       and self.find_friendly_time(card_text) is None and not self.has_raw_iso_time(card_text),
                       f"browser denied card: {card_text[:240]}")
            self.results["ac2_browser_denied_text"] = card_text[:600]
        finally:
            os.chmod(self.fixture_file, 0o600)

        st, card_data = self.render("summary-card", {"platform": "web", "ui_version": 10, "size": "compact"})
        self.check("AC2/restored-after-denied",
                   self.view_values(card_data.get("view", {})) == ["2"]
                   and "未授权" not in self.view_text(card_data.get("view", {})),
                   "fresh summary restored after permission restored")

    def extension_list(self):
        st, data, raw = self.api("GET", "/api/v1/extensions")
        if isinstance(data, dict):
            return data.get("extensions", [])
        if isinstance(data, list):
            return data
        return []

    def scenario_ac3(self):
        before_ui = self.api("GET", "/api/v1/extensions/-/ui")[1]
        before_list = self.extension_list()
        neighbor_before = next((e for e in before_list if e.get("id") == "pa23-neighbor"), None)
        self.check("AC3/neighbor-installed", neighbor_before is not None and any(
            u.get("extension") == "pa23-neighbor" for u in before_ui.get("ui", [])),
            "neighbor extension contributes UI before disabling")
        others_before = sorted(
            json.dumps({k: e.get(k) for k in ("id", "version", "source", "enabled")}, sort_keys=True)
            for e in before_list if e.get("id") != "personal-summary"
        )

        p = self.cli(["disable", "personal-summary"], label="disable-personal-summary")
        self.results["ac3_disable_cli"] = {"exit": p.returncode, "stdout": self.redact(p.stdout)}
        time.sleep(1.5)
        st, ui_after, _ = self.api("GET", "/api/v1/extensions/-/ui")
        personal_entries = [u for u in ui_after.get("ui", []) if u.get("extension") == "personal-summary"]
        self.check("AC3/entry-removed", st == 200 and personal_entries == [],
                   f"personal-summary UI entries after disable: {personal_entries}")
        after_list = self.extension_list()
        others_after = sorted(
            json.dumps({k: e.get(k) for k in ("id", "version", "source", "enabled")}, sort_keys=True)
            for e in after_list if e.get("id") != "personal-summary"
        )
        self.check("AC3/other-extensions-unchanged", others_before == others_after,
                   "other extensions' id/version/source/enabled unchanged")
        personal_after = next((e for e in after_list if e.get("id") == "personal-summary"), {})
        self.check("AC3/disabled-state", personal_after.get("enabled") is False,
                   f"personal-summary enabled={personal_after.get('enabled')}")

        self.hashes["synthetic_spaces_json_after_disable"] = sha256_file(self.fixture_file)
        self.hashes["spaces_binary_after_disable"] = sha256_file(self.spaces_copy)
        self.check("AC3/records-unchanged",
                   self.hashes["synthetic_spaces_json_before"] == self.hashes["synthetic_spaces_json_after_disable"],
                   "synthetic records SHA-256 unchanged after disable")
        self.check("AC3/spaces-binary-unchanged",
                   self.hashes["spaces_binary_source_sha256"] == self.hashes["spaces_binary_after_disable"],
                   "Spaces binary unchanged")
        data_dir = self.root / "persona" / "extensions" / "data" / "personal-summary"
        files = [str(p.relative_to(data_dir)) for p in data_dir.rglob("*") if p.is_file()] if data_dir.exists() else []
        self.results["ac3_extension_data_dir_files"] = files
        self.check("AC3/cache-cleared", files == [],
                   f"extension data dir has no persisted summary/cache files: {files}")

        out = self.browser(self.overview_steps(wait_text="Neighbor Card", screenshot="ac3-disabled-overview.png", extra=[
            {"op": "containsTexts", "name": "hasPersonal", "texts": {
                "hasTitle": "Personal 摘要", "hasExpense": "支出", "hasNeighbor": "Neighbor Card"
            }},
            {"op": "sidebarLinks", "name": "sidebar"},
        ], expect_card=False), "ac3")
        state = next((r.get("value") for r in out["results"] if r.get("name") == "hasPersonal"), {}) or {}
        sidebar_rows = next((r.get("value") for r in out["results"] if r.get("op") == "sidebarLinks"), []) or []
        personal_nav_hits = [
            row for row in sidebar_rows
            if "Personal 摘要" in (row.get("text") or "") or "/extension/personal-summary" in (row.get("href") or "")
        ]
        self.check("AC3/browser-entry-gone",
                   state.get("hasTitle") is False and state.get("hasExpense") is False
                   and state.get("hasNeighbor") is True and personal_nav_hits == [],
                   f"browser overview after disable: {state} nav={personal_nav_hits}")
        self.results["ac3_browser"] = state

    def scenario_ac4(self):
        # Enable, open, disable in the isolated Persona configuration.
        p = self.cli(["enable", "personal-summary"], label="ac4-enable")
        self.results["ac4_enable_cli"] = {"exit": p.returncode, "stdout": self.redact(p.stdout)}
        def card_listed():
            st, ui, _ = self.api("GET", "/api/v1/extensions/-/ui")
            return st == 200 and any(u.get("extension") == "personal-summary" and u.get("id") == "summary-card" for u in ui.get("ui", []))
        self.wait_for(card_listed, timeout=20, message="card listed after enable")
        self.wait_running()

        out = self.browser(self.overview_steps(wait_text="支出", screenshot="ac4-enabled-overview.png", extra=[
            {"op": "clickCard", "cardHref": "/extension/personal-summary"},
            {"op": "waitUrl", "contains": "/extension/personal-summary", "timeoutMs": 10000},
            {"op": "waitText", "text": "只读摘要", "timeoutMs": 10000},
            {"op": "clickText", "text": "刷新", "waitMs": 1500},
            {"op": "waitText", "text": "只读摘要", "timeoutMs": 10000},
            {"op": "screenshot", "path": str(self.root / "ac4-opened-page.png")},
        ]), "ac4-open")
        page_text = out.get("text") or ""
        self.check("AC4/open",
                   "/extension/personal-summary" in out.get("href", "")
                   and "只读摘要" in page_text and "支出" in page_text
                   and self.has_standalone_token(page_text, "2")
                   and self.find_friendly_time(page_text) is not None
                   and not self.has_raw_iso_time(page_text)
                   and "s1:expense" not in page_text,
                   f"opened page after enable: href={out.get('href')}")

        p = self.cli(["disable", "personal-summary"], label="ac4-disable")
        self.results["ac4_disable_cli"] = {"exit": p.returncode, "stdout": self.redact(p.stdout)}
        time.sleep(1.5)
        out2 = self.browser(self.overview_steps(wait_text="Neighbor Card", screenshot="ac4-disabled-overview.png", extra=[
            {"op": "containsTexts", "name": "state", "texts": {"hasPersonal": "Personal 摘要", "hasExpense": "支出"}},
        ], expect_card=False), "ac4-closed")
        state = next((r.get("value") for r in out2["results"] if r.get("name") == "state"), {}) or {}
        self.check("AC4/disable", state.get("hasPersonal") is False and state.get("hasExpense") is False,
                   f"overview after disable: {state}")
        self.results["ac4"] = {
            "enable_exit": self.results["ac4_enable_cli"]["exit"],
            "opened_href": out.get("href"),
            "page_has_summary": "只读摘要" in page_text and "支出" in page_text,
            "disable_exit": self.results["ac4_disable_cli"]["exit"],
            "overview_after_disable": state,
        }

    def scenario_ac5(self, budget_ms):
        p = self.cli(["enable", "personal-summary"], label="ac5-enable")
        self.results["ac5_enable_cli"] = {"exit": p.returncode, "stdout": self.redact(p.stdout)}
        def card_listed():
            st, ui, _ = self.api("GET", "/api/v1/extensions/-/ui")
            return st == 200 and any(u.get("extension") == "personal-summary" and u.get("id") == "summary-card" for u in ui.get("ui", []))
        self.wait_for(card_listed, timeout=20, message="card listed before perf")
        self.wait_running()
        out = self.browser(self.overview_steps(extra=[
            {"op": "perfOpenCard", "cardText": "Personal 摘要", "cardHref": "/extension/personal-summary", "markerText": "只读摘要",
             "warmups": 5, "runs": 30, "timeoutMs": 5000, "thresholdMs": budget_ms},
        ]), "ac5-perf")
        perf = next((r for r in out["results"] if r.get("op") == "perfOpenCard"), None)
        self.check("AC5/perf-present", perf is not None, "performance result recorded")
        self.results["ac5_perf"] = perf
        self.check("AC5/no-failures", perf["failures"] == 0, f"failures={perf['failures']}")
        self.check("AC5/p95-budget", perf["p95_ms"] <= budget_ms,
                   f"P95={perf['p95_ms']} ms <= {budget_ms} ms (29th of 30: {perf.get('p95_index_1based')})")

        # Supplementary: fresh extension UI render latency through the hub API (no web view cache).
        render_samples = []
        render_failures = 0
        for i in range(35):
            t0 = time.perf_counter()
            st, _, _ = self.api("POST", "/api/v1/extensions/personal-summary/-/ui/summary",
                                {"context": {"platform": "web", "ui_version": 10}})
            dt = (time.perf_counter() - t0) * 1000.0
            if st != 200:
                render_failures += 1
            if i >= 5:
                render_samples.append(round(dt, 3))
        sorted_rs = sorted(render_samples)
        idx = min(len(sorted_rs) - 1, int(-(-0.95 * len(sorted_rs) // 1)) - 1)
        self.results["ac5_api_render_perf"] = {
            "note": "fresh POST /api/v1/extensions/personal-summary/-/ui/summary (bridge re-read each call); supplementary to the user-action click-to-visible measurement",
            "warmups": 5, "runs": 30, "failures": render_failures,
            "samples": render_samples,
            "min_ms": sorted_rs[0], "median_ms": sorted_rs[len(sorted_rs) // 2],
            "p95_ms": sorted_rs[idx], "max_ms": sorted_rs[-1], "p95_index_1based": idx + 1,
        }

    # ---------- cleanup ----------
    def stop_chrome(self):
        cleanup = {"profile": str(self.chrome_profile)}
        if self.chrome_proc is not None:
            try:
                os.killpg(self.chrome_proc.pid, signal.SIGTERM)
            except Exception:
                pass
            time.sleep(1.0)
            try:
                os.killpg(self.chrome_proc.pid, signal.SIGKILL)
            except Exception:
                pass
        # Kill only processes whose command line names our temporary profile.
        def matching_pids():
            out = subprocess.run(["ps", "-axo", "pid,command"], capture_output=True, text=True).stdout
            pids = []
            for line in out.splitlines():
                if str(self.chrome_profile) in line and (
                    "Google Chrome" in line or "chrome_crashpad_handler" in line or "Google Chrome Helper" in line
                ):
                    try:
                        pids.append(int(line.strip().split()[0]))
                    except Exception:
                        pass
            return pids
        pids = matching_pids()
        for pid in pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except Exception:
                pass
        time.sleep(0.5)
        remaining = matching_pids()
        cleanup["killed_pids"] = pids
        cleanup["remaining_pids"] = remaining
        cleanup["clean"] = len(remaining) == 0
        self.results["chrome_cleanup"] = cleanup
        self.check("cleanup/chrome", cleanup["clean"], f"no Chrome processes remain for temporary profile: {remaining}")

    def stop_host(self):
        if self.hub_proc is not None:
            try:
                os.killpg(self.hub_proc.pid, signal.SIGTERM)
            except Exception:
                pass
            time.sleep(1.0)
            try:
                os.killpg(self.hub_proc.pid, signal.SIGKILL)
            except Exception:
                pass
        if getattr(self, "pg_bin", None) and (self.root / "pgdata").exists():
            subprocess.run([str(self.pg_bin / "pg_ctl"), "-D", str(self.root / "pgdata"), "-m", "fast", "stop"],
                           capture_output=True, timeout=30)

    def save_evidence(self):
        ev = self.args.evidence_dir
        if not ev:
            return
        ev = pathlib.Path(ev)
        ev.mkdir(parents=True, exist_ok=True)
        (ev / "host_verify_transcript.json").write_text(json.dumps(self.transcript, ensure_ascii=False, indent=2) + "\n")
        (ev / "host_verify_results.json").write_text(self.redact(json.dumps({
            "results": self.results,
            "hashes": self.hashes,
            "checks": self.checks,
        }, ensure_ascii=False, indent=2)) + "\n")
        for name in ("ac1-overview.png", "ac1-page.png", "ac2-stale-card.png", "ac2-denied-card.png",
                     "ac3-disabled-overview.png", "ac4-enabled-overview.png", "ac4-opened-page.png",
                     "ac4-disabled-overview.png"):
            src = self.root / name
            if src.exists():
                shutil.copy2(src, ev / name)
        for name in ("hub.log", "chrome.log"):
            src = self.root / name
            if src.exists():
                (ev / name).write_text(self.redact(src.read_text(errors="replace")))
        if self.results.get("ac5_perf"):
            (ev / "ac5_perf_samples.json").write_text(json.dumps(self.results["ac5_perf"], indent=2) + "\n")

    def run(self):
        success = False
        error = None
        try:
            self.setup()
            self.prepare_fixture()
            self.prepare_packages()
            self.install_extension()
            self.start_chrome()
            self.scenario_ac1()
            self.scenario_ac2()
            self.scenario_ac3()
            self.scenario_ac4()
            self.scenario_ac5(self.args.perf_budget_ms)
            hub_log_path = self.root / "hub.log"
            hub_log = hub_log_path.read_text(errors="replace") if hub_log_path.exists() else ""
            successful_price_reads = [
                line for line in hub_log.splitlines()
                if re.search(r"read \d+ priced models from openrouter\.ai", line)
            ]
            blocked_price_reads = [line for line in hub_log.splitlines() if "openrouter.ai not read" in line]
            self.results["outbound_openrouter"] = {
                "successful_price_reads": successful_price_reads[:5],
                "blocked_attempts": blocked_price_reads[:5],
                "mitigation": "isolated hub/assistant env HTTP(S)_PROXY=http://127.0.0.1:9 with NO_PROXY=127.0.0.1,localhost",
            }
            self.check("side-effects/openrouter-blocked", not successful_price_reads,
                       f"no successful openrouter price read in isolated hub log; blocked lines={len(blocked_price_reads)}")
            success = True
        except Exception as e:
            error = f"{type(e).__name__}: {e}"
        finally:
            try:
                self.stop_chrome()
            except Exception as e:
                self.checks.append({"name": "cleanup/chrome", "ok": False, "detail": str(e)})
                success = False
            try:
                self.stop_host()
            except Exception:
                pass
        self.results["verdict"] = "PASS" if success else "FAIL"
        if error:
            self.results["error"] = error
        try:
            self.save_evidence()
        except Exception as e:
            print("evidence save failed:", e, file=sys.stderr)
        if not self.args.keep_temp:
            shutil.rmtree(self.root, ignore_errors=True)
        else:
            print("kept temp root:", self.root)
        print(json.dumps({
            "verdict": self.results["verdict"],
            "error": error,
            "checks": self.checks,
            "ac5_perf": self.results.get("ac5_perf"),
            "chrome_cleanup": self.results.get("chrome_cleanup"),
        }, ensure_ascii=False, indent=2))
        return 0 if success else 1


def main():
    parser = argparse.ArgumentParser()
    here = pathlib.Path(__file__).resolve().parent
    repo_root = here.parent.parent
    parser.add_argument("--extension-dir", default=str(repo_root / "host" / "extension"))
    parser.add_argument("--bridge-bin", default=str(repo_root / "bridge" / ".build" / "release" / "pa-bridge"))
    parser.add_argument("--spaces-bin", default=None)
    parser.add_argument("--personad-bin", default=str(real_user_home() / ".persona/bin/personad"))
    parser.add_argument("--pg-bin", default=None)
    parser.add_argument("--chrome-bin", default="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    parser.add_argument("--node-bin", default=None)
    parser.add_argument("--evidence-dir", default=None)
    parser.add_argument("--perf-budget-ms", type=float, default=500.0)
    parser.add_argument("--keep-temp", action="store_true")
    args = parser.parse_args()
    try:
        args.spaces_bin = resolve_spaces_bin(args.spaces_bin)
    except FileNotFoundError as exc:
        raise SystemExit(str(exc))
    if not (os.path.isfile(args.spaces_bin) and os.access(args.spaces_bin, os.X_OK)):
        raise SystemExit(f"Spaces binary not found or not executable: {args.spaces_bin}")
    for field in ("extension_dir", "bridge_bin", "spaces_bin", "personad_bin", "chrome_bin",
                  "pg_bin", "node_bin", "evidence_dir"):
        value = getattr(args, field, None)
        if value:
            setattr(args, field, str(pathlib.Path(value).expanduser().resolve()))
    v = Verify(args)
    return v.run()


if __name__ == "__main__":
    raise SystemExit(main())
