#!/usr/bin/env python3
"""AC5 Release performance measurement protocol for PA-02.

Protocol (GEMINI.md + 02-reader.md):
- Same Mac, Release build of pa-bridge, fixed synthetic data, isolated temp HOME + explicit --data
  against the real installed spaces-darwin-arm64 binary over stdio.
- Measures two synthetic CLI queries (1: preview --page-size 1 with 2 pages + full rescan;
  2: lookup --id e3 with rescan) including process startup, handshake, pagination & rescan.
- 5 warmups + 30 measured runs, sorted 29th sample (1-indexed, index 28) is P95.
- Never drops timeouts or outliers; threshold <= 2000 ms (2 s).
"""
import argparse
import hashlib
import json
import os
import pathlib
import platform
import subprocess
import tempfile
import time

from spaces_discovery import resolve_spaces_bin


def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_two_queries(bridge_bin: str, spaces_bin: str, data_dir: pathlib.Path, home_dir: pathlib.Path, timeout_sec: float = 30.0):
    env = {
        "HOME": str(home_dir),
        "TMPDIR": str(home_dir),
        "PATH": "/usr/bin:/bin",
        "PERSONA_SPACES_DATA": str(data_dir),
    }
    cmd1 = [
        bridge_bin, "preview",
        "--data", str(data_dir),
        "--spaces-bin", spaces_bin,
        "--space", "s1",
        "--category", "expense",
        "--allow", "s1:expense",
        "--page-size", "1",
        "--format", "json",
    ]
    cmd2 = [
        bridge_bin, "lookup",
        "--data", str(data_dir),
        "--spaces-bin", spaces_bin,
        "--space", "s1",
        "--category", "expense",
        "--id", "e3",
        "--allow", "s1:expense",
        "--format", "json",
    ]

    t0 = time.perf_counter()
    timed_out = False
    p1 = None
    p2 = None

    try:
        p1 = subprocess.run(cmd1, capture_output=True, text=True, env=env, cwd=str(home_dir), timeout=timeout_sec)
    except subprocess.TimeoutExpired:
        timed_out = True
    t1 = time.perf_counter()

    if not timed_out:
        try:
            p2 = subprocess.run(cmd2, capture_output=True, text=True, env=env, cwd=str(home_dir), timeout=timeout_sec)
        except subprocess.TimeoutExpired:
            timed_out = True
    t2 = time.perf_counter()

    ok = (not timed_out and p1 is not None and p2 is not None and p1.returncode == 0 and p2.returncode == 0)
    if ok:
        try:
            j1 = json.loads(p1.stdout)
            j2 = json.loads(p2.stdout)
            ok = (j1.get("total") == 2 and len(j1.get("entities", [])) == 2 and j2.get("entity", {}).get("id") == "e3")
        except (ValueError, TypeError, AttributeError):
            ok = False

    return {
        "preview_ms": round((t1 - t0) * 1000.0, 3),
        "lookup_ms": round((t2 - t1) * 1000.0, 3),
        "total_ms": round((t2 - t0) * 1000.0, 3),
        "preview_exit": p1.returncode if p1 is not None else -1,
        "lookup_exit": p2.returncode if p2 is not None else -1,
        "timed_out": timed_out,
        "ok": ok,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--spaces-bin", default=None)
    parser.add_argument("--warmups", type=int, default=5)
    parser.add_argument("--runs", type=int, default=30)
    parser.add_argument("--budget-ms", type=float, default=2000.0)
    parser.add_argument("--out", default=None)
    args = parser.parse_args()
    args.bridge_bin = os.path.abspath(args.bridge_bin)
    try:
        args.spaces_bin = resolve_spaces_bin(args.spaces_bin)
    except FileNotFoundError as exc:
        raise SystemExit(str(exc))

    if not os.path.isfile(args.bridge_bin):
        raise SystemExit(f"Release bridge binary not found: {args.bridge_bin}")
    if not (os.path.isfile(args.spaces_bin) and os.access(args.spaces_bin, os.X_OK)):
        raise SystemExit(f"Spaces binary not found or not executable: {args.spaces_bin}")

    fixture = {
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
                        "values": {"amount": 286, "note": "第一笔"},
                        "created": "2026-12-26T04:34:00Z",
                        "updated": "2026-12-26T04:34:00Z",
                    },
                    {
                        "id": "e3",
                        "type": "expense",
                        "title": "午饭",
                        "status": "已核",
                        "values": {"amount": 120, "note": "第二笔"},
                        "created": "2026-12-26T04:35:00Z",
                        "updated": "2026-12-26T04:35:00Z",
                    },
                    {
                        "id": "e9",
                        "type": "secret",
                        "title": "无关分类标题",
                        "status": "完成",
                        "values": {"body": "hidden"},
                        "created": "2026-12-26T04:36:00Z",
                        "updated": "2026-12-26T04:36:00Z",
                    },
                ],
            }
        ],
    }

    with tempfile.TemporaryDirectory(prefix="pa02-bench-") as root_str:
        root = pathlib.Path(root_str)
        data_dir = root / "data"
        home_dir = root / "home"
        data_dir.mkdir()
        home_dir.mkdir()
        data_file = data_dir / "spaces.json"
        data_file.write_bytes(json.dumps(fixture, ensure_ascii=False, sort_keys=True).encode("utf-8"))
        hash_before = sha256_file(data_file)

        warmup_samples = []
        for idx in range(1, args.warmups + 1):
            s = run_two_queries(args.bridge_bin, args.spaces_bin, data_dir, home_dir)
            s["run"] = idx
            warmup_samples.append(s)

        measured_samples = []
        for idx in range(1, args.runs + 1):
            s = run_two_queries(args.bridge_bin, args.spaces_bin, data_dir, home_dir)
            s["run"] = idx
            measured_samples.append(s)

        hash_after = sha256_file(data_file)
        assert hash_after == hash_before, "Fixture modified during benchmark!"

    totals = [s["total_ms"] for s in measured_samples]
    sorted_totals = sorted(totals)
    failures = sum(1 for s in measured_samples if not s["ok"])

    # Per GEMINI.md protocol: 30 samples, sorted 29th (1-indexed -> index 28) is P95
    p95_index = min(len(sorted_totals) - 1, 28) if len(sorted_totals) == 30 else int(len(sorted_totals) * 0.95) - 1
    p95_ms = sorted_totals[p95_index]
    p50_ms = sorted_totals[len(sorted_totals) // 2]

    result = {
        "protocol": "5 warmups + 30 measured runs, sorted 29th (1-indexed) = P95, no outlier removal",
        "device": f"{platform.system()} {platform.mac_ver()[0]} {platform.machine()}",
        "build_configuration": "Release",
        "workload": "2 synthetic CLI queries (preview --page-size 1 across 2 pages + full rescan, plus lookup --id e3 + rescan) against real spaces-darwin-arm64 stdio in isolated HOME",
        "dataset": "1 space, 2 categories (expense: 2 same-title items, secret: 1 hidden item)",
        "baseline_p95_ms": "unsupported (no standalone Mac read bridge in baseline)",
        "budget_ms": args.budget_ms,
        "warmups_count": args.warmups,
        "measured_count": args.runs,
        "failures": failures,
        "min_ms": sorted_totals[0],
        "p50_ms": p50_ms,
        "p95_ms": p95_ms,
        "max_ms": sorted_totals[-1],
        "within_budget": (failures == 0 and p95_ms <= args.budget_ms),
        "fixture_sha256_unchanged": (hash_before == hash_after),
        "raw_total_ms_samples": totals,
        "sorted_total_ms_samples": sorted_totals,
        "warmup_records": warmup_samples,
        "measured_records": measured_samples,
    }

    rendered = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.out:
        out_path = pathlib.Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")

    print(
        f"AC5 Release Benchmark: runs={args.runs}, failures={failures}, "
        f"min={result['min_ms']} ms, p50={p50_ms} ms, P95(29th)={p95_ms} ms, max={result['max_ms']} ms "
        f"(budget <= {args.budget_ms} ms)"
    )
    if failures > 0 or p95_ms > args.budget_ms:
        print("FAIL: Exceeded budget or had failures!")
        return 1
    print("PASS AC5 Release P95 within budget.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
