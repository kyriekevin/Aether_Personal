#!/usr/bin/env python3
"""AC4 replayable isolated-HOME verification against the real installed Spaces binary.

Uses ONLY synthetic fixtures inside a temporary directory and an external stdio wire tap
to independently prove zero write MCP tool calls and byte-for-byte unchanged fixture files.
"""
import argparse
import hashlib
import json
import os
import pathlib
import stat
import subprocess
import sys
import tempfile

from spaces_discovery import resolve_spaces_bin

FORBIDDEN_WRITE_TOOLS = {
    "entity_write",
    "delete",
    "space_write",
    "type_write",
    "entity_derive",
    "trip_setup",
    "trip_shift",
    "trip_import_apply",
    "trip_split_apply",
    "trip_restore_booking",
}


def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def make_wire_tap(tap_dir: pathlib.Path, real_bin: str, wire_log: pathlib.Path) -> pathlib.Path:
    """Create a transparent stdio wrapper around the real Spaces binary that logs all outbound JSON-RPC."""
    tap_script = tap_dir / "spaces-wire-tap"
    tap_script.write_text(
        f"""#!/usr/bin/python3
import os, subprocess, sys, threading

real_bin = {json.dumps(real_bin)}
log_path = {json.dumps(str(wire_log))}

proc = subprocess.Popen(
    [real_bin] + sys.argv[1:],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)

def pump_in():
    with open(log_path, "ab") as lf:
        while True:
            line = sys.stdin.buffer.readline()
            if not line:
                break
            lf.write(line)
            lf.flush()
            proc.stdin.write(line)
            proc.stdin.flush()
    proc.stdin.close()

def pump_out(src, dst):
    src_fd = src.fileno()
    dst_fd = dst.fileno()
    while True:
        chunk = os.read(src_fd, 4096)
        if not chunk:
            break
        os.write(dst_fd, chunk)

t_in = threading.Thread(target=pump_in, daemon=True)
t_out = threading.Thread(target=pump_out, args=(proc.stdout, sys.stdout.buffer), daemon=True)
t_err = threading.Thread(target=pump_out, args=(proc.stderr, sys.stderr.buffer), daemon=True)
t_in.start()
t_out.start()
t_err.start()
rc = proc.wait()
t_in.join(timeout=2)
t_out.join(timeout=2)
t_err.join(timeout=2)
sys.exit(rc)
""",
        encoding="utf-8",
    )
    os.chmod(tap_script, 0o755)
    return tap_script


def run_cli(bridge_bin: str, args: list, isolated_home: pathlib.Path, data_dir: pathlib.Path):
    env = {
        "HOME": str(isolated_home),
        "TMPDIR": str(isolated_home),
        "PATH": "/usr/bin:/bin",
        "PERSONA_SPACES_DATA": str(data_dir),
    }
    p = subprocess.run(
        [bridge_bin] + args,
        capture_output=True,
        text=True,
        env=env,
        cwd=str(isolated_home),
        timeout=30,
    )
    return p.returncode, p.stdout, p.stderr


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--spaces-bin", default=None)
    parser.add_argument("--evidence-dir", default=None)
    args = parser.parse_args()
    args.bridge_bin = os.path.abspath(args.bridge_bin)
    try:
        args.spaces_bin = resolve_spaces_bin(args.spaces_bin)
    except FileNotFoundError as exc:
        raise SystemExit(str(exc))

    if not os.path.isfile(args.bridge_bin):
        raise SystemExit(f"Bridge binary not found: {args.bridge_bin}")
    if not (os.path.isfile(args.spaces_bin) and os.access(args.spaces_bin, os.X_OK)):
        raise SystemExit(f"Spaces binary not found or not executable: {args.spaces_bin}")

    evidence_dir = pathlib.Path(args.evidence_dir) if args.evidence_dir else None
    if evidence_dir:
        evidence_dir.mkdir(parents=True, exist_ok=True)

    transcript = []
    hash_proofs = []

    with tempfile.TemporaryDirectory(prefix="pa02-replay-") as root_str:
        root = pathlib.Path(root_str)
        home_dir = root / "isolated_home"
        home_dir.mkdir()
        tap_dir = root / "tap"
        tap_dir.mkdir()
        wire_log = root / "wire_outbound.jsonl"
        tap_bin = make_wire_tap(tap_dir, args.spaces_bin, wire_log)

        # Fixture 1: Main synthetic dataset (2 same-title items + 1 unrelated secret category)
        main_dir = root / "data_main"
        main_dir.mkdir()
        main_fixture = {
            "format": 1,
            "seq": 10,
            "spaces": [
                {
                    "id": "s1",
                    "name": "合成账本",
                    "types": [
                        {
                            "key": "expense",
                            "name": "支出",
                            "props": [
                                {"key": "amount", "name": "金额", "kind": "number"},
                                {"key": "note", "name": "备注", "kind": "text"},
                            ],
                            "flow": [
                                {"name": "待核", "phase": "todo"},
                                {"name": "已核", "phase": "done"},
                            ],
                        },
                        {
                            "key": "secret",
                            "name": "隐私备忘",
                            "props": [{"key": "body", "name": "内容", "kind": "text"}],
                            "flow": [
                                {"name": "草稿", "phase": "todo"},
                                {"name": "完成", "phase": "done"},
                            ],
                        },
                    ],
                    "entities": [
                        {
                            "id": "e2",
                            "type": "expense",
                            "title": "午饭",
                            "status": "已核",
                            "values": {"amount": 286, "note": "周六地铁前午饭"},
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z",
                        },
                        {
                            "id": "e3",
                            "type": "expense",
                            "title": "午饭",
                            "status": "已核",
                            "values": {"amount": 120, "note": "同标题第二笔"},
                            "created": "2026-12-26T04:35:00Z",
                            "updated": "2026-12-26T04:35:00Z",
                        },
                        {
                            "id": "e9",
                            "type": "secret",
                            "title": "无关分类绝密标题",
                            "status": "完成",
                            "values": {"body": "DO_NOT_LEAK"},
                            "created": "2026-12-26T04:36:00Z",
                            "updated": "2026-12-26T04:36:00Z",
                        },
                    ],
                }
            ],
        }
        main_file = main_dir / "spaces.json"
        main_file.write_bytes(json.dumps(main_fixture, ensure_ascii=False, sort_keys=True).encode("utf-8"))
        main_hash_before = sha256_file(main_file)

        cases = [
            (
                "categories_text",
                ["categories", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--allow", "s1:expense", "--clock", "2026-12-26T04:34:00Z", "--format", "text"],
                main_dir,
                0,
            ),
            (
                "preview_2pages_text",
                ["preview", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--allow", "s1:expense", "--page-size", "1", "--clock", "2026-12-26T04:34:00Z", "--format", "text"],
                main_dir,
                0,
            ),
            (
                "preview_2pages_json",
                ["preview", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--allow", "s1:expense", "--page-size", "1", "--clock", "2026-12-26T04:34:00Z", "--format", "json"],
                main_dir,
                0,
            ),
            (
                "lookup_e2_text",
                ["lookup", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--clock", "2026-12-26T04:34:00Z", "--format", "text"],
                main_dir,
                0,
            ),
            (
                "lookup_e3_json",
                ["lookup", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--id", "e3", "--allow", "s1:expense", "--clock", "2026-12-26T04:34:00Z", "--format", "json"],
                main_dir,
                0,
            ),
            (
                "denied_unallowed_category",
                ["preview", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "secret", "--allow", "s1:expense", "--format", "json"],
                main_dir,
                12,
            ),
            (
                "denied_cross_category_lookup",
                ["lookup", "--data", str(main_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--id", "e9", "--allow", "s1:expense", "--format", "json"],
                main_dir,
                12,
            ),
        ]

        for label, cli_args, ddir, expected_rc in cases:
            rc, out, err = run_cli(args.bridge_bin, cli_args, home_dir, ddir)
            assert rc == expected_rc, f"{label}: expected rc {expected_rc}, got {rc}\nstdout={out}\nstderr={err}"
            assert "无关分类绝密标题" not in out and "DO_NOT_LEAK" not in out, f"{label}: leaked unrelated category!"
            if "--format" in cli_args and cli_args[cli_args.index("--format") + 1] == "json" and rc == 0:
                parsed = json.loads(out)
                assert "mcp_audit" not in parsed, f"{label}: main JSON output must not contain mcp_audit"
            transcript.append({
                "case": label,
                "command": ["pa-bridge"] + [a.replace(str(root), "<ISOLATED_TMP>") for a in cli_args],
                "exit_code": rc,
                "stdout": out,
                "stderr": err,
            })

        main_hash_after = sha256_file(main_file)
        assert main_hash_after == main_hash_before, "main spaces.json changed!"
        hash_proofs.append({
            "fixture": "data_main/spaces.json",
            "sha256_before": main_hash_before,
            "sha256_after": main_hash_after,
            "unchanged": True,
        })

        # Fixture 2: One-phase invalid type
        bad_dir = root / "data_onephase"
        bad_dir.mkdir()
        bad_file = bad_dir / "spaces.json"
        bad_file.write_bytes(json.dumps({
            "format": 1, "seq": 1,
            "spaces": [{"id": "s1", "name": "Bad", "types": [{"key": "bad", "name": "BadType", "props": [], "flow": [{"name": "only", "phase": "todo"}]}], "entities": []}]
        }).encode("utf-8"))
        bad_before = sha256_file(bad_file)
        rc, out, err = run_cli(args.bridge_bin, ["preview", "--data", str(bad_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "bad", "--allow", "s1:bad", "--format", "json"], home_dir, bad_dir)
        assert rc == 10, f"onephase expected 10, got {rc}: {out}"
        bad_after = sha256_file(bad_file)
        assert bad_after == bad_before
        transcript.append({"case": "invalid_one_phase", "command": ["pa-bridge", "preview", "--data", "<ISOLATED_TMP>/data_onephase", "..."], "exit_code": rc, "stdout": out, "stderr": err})
        hash_proofs.append({"fixture": "data_onephase/spaces.json", "sha256_before": bad_before, "sha256_after": bad_after, "unchanged": True})

        # Fixture 3: Empty store
        empty_dir = root / "data_empty"
        empty_dir.mkdir()
        empty_file = empty_dir / "spaces.json"
        empty_file.write_bytes(json.dumps({"format": 1, "seq": 0, "spaces": []}).encode("utf-8"))
        empty_before = sha256_file(empty_file)
        rc, out, err = run_cli(args.bridge_bin, ["preview", "--data", str(empty_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--allow", "s1:expense", "--format", "json"], home_dir, empty_dir)
        assert rc == 11, f"empty expected 11, got {rc}: {out}"
        empty_after = sha256_file(empty_file)
        assert empty_after == empty_before
        transcript.append({"case": "empty_store", "command": ["pa-bridge", "preview", "--data", "<ISOLATED_TMP>/data_empty", "..."], "exit_code": rc, "stdout": out, "stderr": err})
        hash_proofs.append({"fixture": "data_empty/spaces.json", "sha256_before": empty_before, "sha256_after": empty_after, "unchanged": True})

        # Fixture 4: OS Permission denied (chmod 000)
        perm_dir = root / "data_denied"
        perm_dir.mkdir()
        perm_file = perm_dir / "spaces.json"
        perm_file.write_bytes(main_file.read_bytes())
        perm_before = sha256_file(perm_file)
        os.chmod(perm_file, 0o000)
        try:
            rc, out, err = run_cli(args.bridge_bin, ["preview", "--data", str(perm_dir), "--spaces-bin", str(tap_bin), "--space", "s1", "--category", "expense", "--allow", "s1:expense", "--format", "json"], home_dir, perm_dir)
        finally:
            os.chmod(perm_file, 0o600)
        assert rc == 12, f"denied expected 12, got {rc}: {out}"
        perm_after = sha256_file(perm_file)
        assert perm_after == perm_before
        transcript.append({"case": "os_permission_denied", "command": ["pa-bridge", "preview", "--data", "<ISOLATED_TMP>/data_denied", "..."], "exit_code": rc, "stdout": out, "stderr": err})
        hash_proofs.append({"fixture": "data_denied/spaces.json", "sha256_before": perm_before, "sha256_after": perm_after, "unchanged": True})

        # Analyze independent external wire log
        wire_lines = [line for line in wire_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        methods_count = {}
        tools_called = {}
        for line in wire_lines:
            msg = json.loads(line)
            m = msg.get("method", "")
            methods_count[m] = methods_count.get(m, 0) + 1
            if m == "tools/call":
                tname = msg.get("params", {}).get("name", "")
                tools_called[tname] = tools_called.get(tname, 0) + 1
                assert tname not in FORBIDDEN_WRITE_TOOLS, f"FORBIDDEN WRITE TOOL CALLED: {tname}"
                assert tname in {"schema", "query"}, f"Unexpected tool called: {tname}"

        audit_summary = {
            "total_outbound_jsonrpc_messages": len(wire_lines),
            "methods_count": methods_count,
            "tools_called": tools_called,
            "write_tool_calls": 0,
            "only_read_only_tools_used": set(tools_called.keys()).issubset({"schema", "query"}),
            "fixture_sha256_proofs": hash_proofs,
        }

        if evidence_dir:
            (evidence_dir / "ac4_replay_transcript.json").write_text(
                json.dumps(transcript, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
            )
            (evidence_dir / "ac4_wire_outbound.jsonl").write_text(
                "\n".join(wire_lines) + "\n", encoding="utf-8"
            )
            (evidence_dir / "ac4_zero_write_proof.json").write_text(
                json.dumps(audit_summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
            )
            # Also save human-readable CLI samples for owner review
            sample_txt = []
            for entry in transcript:
                sample_txt.append(f"=== {entry['case']} (exit={entry['exit_code']}) ===")
                sample_txt.append("CMD: " + " ".join(entry["command"]))
                sample_txt.append(entry["stdout"].rstrip())
                sample_txt.append("")
            (evidence_dir / "ac4_cli_samples.txt").write_text("\n".join(sample_txt), encoding="utf-8")

        print(json.dumps(audit_summary, ensure_ascii=False, indent=2))
        print("PASS AC4 isolated-HOME real-package replay: 0 write calls, all fixture SHA-256 unchanged.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
