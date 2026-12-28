#!/usr/bin/env python3
"""Build synthetic read-only space packages for PA-03 using the real Release pa-bridge CLI.

Only synthetic fixtures inside temporary directories and an isolated HOME are used.
Outputs versioned package files (package_version=1) consumed by the iPhone file picker import.
"""
import argparse
import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile

from spaces_discovery import resolve_spaces_bin

PACKAGE_VERSION = 1
PACKAGE_KIND = "personal.readonly-space-package"


def canonical_json(obj) -> str:
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def entity_fingerprint(entry: dict) -> str:
    raw = {
        "id": entry["id"],
        "type": entry["category_key"],
        "title": entry["title"],
        "status": entry["status"],
        "phase": entry["phase"],
        "values": entry["values"],
        "created": entry.get("created"),
        "updated": entry.get("updated"),
    }
    return hashlib.sha256(canonical_json(raw).encode("utf-8")).hexdigest()


def content_fingerprint(source_instance: str, space_id: str, observed_at: str, entries: list) -> str:
    canonical_entries = []
    for entry in sorted(entries, key=lambda item: item["id"]):
        item = {
            "category_key": entry["category_key"],
            "fingerprint": entry["fingerprint"],
            "id": entry["id"],
            "phase": entry["phase"],
            "space_id": entry["space_id"],
            "status": entry["status"],
            "title": entry["title"],
            "values": entry["values"],
        }
        if "created" in entry:
            item["created"] = entry["created"]
        if "updated" in entry:
            item["updated"] = entry["updated"]
        canonical_entries.append(item)
    payload = {
        "entry_count": len(canonical_entries),
        "entries": canonical_entries,
        "observed_at": observed_at,
        "source_instance": source_instance,
        "space_id": space_id,
    }
    return hashlib.sha256(canonical_json(payload).encode("utf-8")).hexdigest()


def recompute_fingerprints(package: dict) -> dict:
    for entry in package["entries"]:
        entry["fingerprint"] = entity_fingerprint(entry)
    package["entry_count"] = len(package["entries"])
    package["content_fingerprint"] = content_fingerprint(
        package["source_instance"],
        package["space"]["id"],
        package["observed_at"],
        package["entries"],
    )
    return package


def run_bridge(bridge_bin: str, args: list, isolated_home: pathlib.Path, data_dir: pathlib.Path):
    env = {
        "HOME": str(isolated_home),
        "TMPDIR": str(isolated_home),
        "PATH": "/usr/bin:/bin",
        "PERSONA_SPACES_DATA": str(data_dir),
    }
    proc = subprocess.run(
        [bridge_bin] + args,
        capture_output=True,
        text=True,
        env=env,
        cwd=str(isolated_home),
        timeout=60,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"pa-bridge failed (rc={proc.returncode}): {' '.join(args)}\nstdout={proc.stdout}\nstderr={proc.stderr}"
        )
    return json.loads(proc.stdout)


def write_fixture(directory: pathlib.Path, fixture: dict) -> pathlib.Path:
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / "spaces.json"
    path.write_bytes(json.dumps(fixture, ensure_ascii=False, sort_keys=True).encode("utf-8"))
    return path


def main_fixture() -> dict:
    return {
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


def update_fixture() -> dict:
    fixture = main_fixture()
    space = fixture["spaces"][0]
    space["entities"] = [
        {
            "id": "e2",
            "type": "expense",
            "title": "午饭",
            "status": "已核",
            "values": {"amount": 390, "note": "更新后的午饭"},
            "created": "2026-12-26T04:34:00Z",
            "updated": "2026-12-26T05:34:00Z",
        },
        # e3 removed in the full replacement package.
        space["entities"][2],
    ]
    return fixture


def truncated_fixture() -> dict:
    fixture = main_fixture()
    space = fixture["spaces"][0]
    space["entities"] = [
        {
            "id": "e2",
            "type": "expense",
            "title": "午饭",
            "status": "已核",
            "values": {"amount": 999, "note": "不应出现"},
            "created": "2026-12-26T04:34:00Z",
            "updated": "2026-12-26T06:34:00Z",
        },
        {
            "id": "e3",
            "type": "expense",
            "title": "午饭",
            "status": "已核",
            "values": {"amount": 888, "note": "缺页条目"},
            "created": "2026-12-26T04:35:00Z",
            "updated": "2026-12-26T06:34:00Z",
        },
        space["entities"][2],
    ]
    return fixture


def perf_fixture(count: int) -> dict:
    fixture = main_fixture()
    space = fixture["spaces"][0]
    entries = []
    for index in range(1, count + 1):
        entries.append(
            {
                "id": f"p{index}",
                "type": "expense",
                "title": f"合成记录 #{index}",
                "status": "已核",
                "values": {"amount": index, "note": f"第 {index} 条合成记录"},
                "created": "2026-12-26T04:00:00Z",
                "updated": "2026-12-26T04:00:00Z",
            }
        )
    entries.append(space["entities"][2])
    space["entities"] = entries
    return fixture


def export_preview(bridge_bin, spaces_bin, isolated_home, data_dir, space_id, category_key, fields, clock):
    allow = f"{space_id}:{category_key}"
    categories_args = [
        "categories",
        "--data", str(data_dir),
        "--spaces-bin", spaces_bin,
        "--allow", allow,
        "--clock", clock,
        "--format", "json",
    ]
    categories_result = run_bridge(bridge_bin, categories_args, isolated_home, data_dir)
    selected = [
        cat for cat in categories_result["categories"]
        if cat["space_id"] == space_id and cat["category_key"] == category_key
    ]
    if len(selected) != 1:
        raise RuntimeError(f"Expected exactly one selected category for {allow}, got {selected}")
    for cat in categories_result["categories"]:
        if cat["space_id"] == space_id and cat["category_key"] != category_key:
            raise RuntimeError(f"categories leaked unselected category: {cat}")

    preview_args = [
        "preview",
        "--data", str(data_dir),
        "--spaces-bin", spaces_bin,
        "--space", space_id,
        "--category", category_key,
        "--allow", allow,
        "--allow-fields", ",".join(fields),
        "--page-size", "200",
        "--clock", clock,
        "--format", "json",
    ]
    preview = run_bridge(bridge_bin, preview_args, isolated_home, data_dir)
    if preview["permitted_fields"] != list(fields):
        raise RuntimeError(f"Unexpected permitted fields: {preview['permitted_fields']}")
    return preview


def build_package(preview: dict) -> dict:
    space_id = preview["space_id"]
    category_key = preview["category_key"]
    observed_at = preview["observed_at"]
    entries = []
    for entity in preview["entities"]:
        provenance = entity["provenance"]
        entry = {
            "id": entity["id"],
            "space_id": provenance["space_id"],
            "category_key": provenance["category_key"],
            "title": entity["title"],
            "status": entity["status"],
            "phase": entity["phase"],
            "values": entity["values"],
            "fingerprint": provenance["fingerprint"],
            "observed_at": provenance["observed_at"],
        }
        if "created" in entity:
            entry["created"] = entity["created"]
        if "updated" in entity:
            entry["updated"] = entity["updated"]
        entries.append(entry)
    if preview["total"] != len(entries):
        raise RuntimeError(f"Preview total {preview['total']} does not match entries {len(entries)}")
    return {
        "package_version": PACKAGE_VERSION,
        "kind": PACKAGE_KIND,
        "source_instance": preview["source_instance"],
        "space": {"id": space_id, "name": preview["space_name"]},
        "observed_at": observed_at,
        "scope": {
            "complete": True,
            "categories": [
                {
                    "space_id": space_id,
                    "category_key": category_key,
                    "category_name": preview["category_name"],
                    "kind": "business",
                    "fields": list(preview["permitted_fields"]),
                }
            ],
        },
        "entry_count": len(entries),
        "content_fingerprint": content_fingerprint(
            preview["source_instance"], space_id, observed_at, entries
        ),
        "entries": entries,
    }


def write_json(path: pathlib.Path, obj: dict) -> dict:
    data = (json.dumps(obj, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    path.write_bytes(data)
    return {
        "file": path.name,
        "sha256": hashlib.sha256(data).hexdigest(),
        "bytes": len(data),
        "entry_count": obj.get("entry_count"),
        "entries_present": len(obj.get("entries", [])),
        "observed_at": obj.get("observed_at"),
        "source_instance": obj.get("source_instance"),
        "space_id": obj.get("space", {}).get("id"),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--spaces-bin", default=None)
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--clock", default="2026-12-26T04:34:00Z")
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

    out_dir = pathlib.Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    manifest = {"scenarios": {}, "no_network": True, "synthetic_only": True}

    with tempfile.TemporaryDirectory(prefix="pa03-export-") as root_str:
        root = pathlib.Path(root_str)
        isolated_home = root / "isolated_home"
        isolated_home.mkdir()

        # All s1 scenario packages share ONE isolated data directory path so the bridge
        # assigns the same source_instance. Replacement identity is scope-aware
        # (source_instance + space + scope), so same-scope packages replace atomically while
        # a different scope for the same source/space coexists instead of clobbering it.
        source_dir = root / "data_main"

        # AC1 main package: only selected expense category/fields leave the Mac.
        write_fixture(source_dir, main_fixture())
        main_preview = export_preview(
            args.bridge_bin, args.spaces_bin, isolated_home, source_dir, "s1", "expense", ["amount", "note"], args.clock
        )
        main_pkg = build_package(main_preview)
        main_text = json.dumps(main_pkg, ensure_ascii=False)
        for forbidden in ("无关分类绝密标题", "DO_NOT_LEAK", '"secret"', '"隐私备忘"'):
            if forbidden in main_text:
                raise RuntimeError(f"Main package leaked unselected category data: {forbidden}")
        if sorted(entry["id"] for entry in main_pkg["entries"]) != ["e2", "e3"]:
            raise RuntimeError("Main package entries mismatch")
        manifest["scenarios"]["ac1-main"] = write_json(out_dir / "ac1-main.json", main_pkg)

        # AC2 full replacement package: e2 updated, e3 removed.
        write_fixture(source_dir, update_fixture())
        update_preview = export_preview(
            args.bridge_bin, args.spaces_bin, isolated_home, source_dir, "s1", "expense", ["amount", "note"], "2026-12-26T05:34:00Z"
        )
        update_pkg = build_package(update_preview)
        if update_pkg["source_instance"] != main_pkg["source_instance"]:
            raise RuntimeError("Update package must share source_instance with main package")
        if [entry["id"] for entry in update_pkg["entries"]] != ["e2"]:
            raise RuntimeError("Update package must contain only updated e2")
        manifest["scenarios"]["ac2-update"] = write_json(out_dir / "ac2-update.json", update_pkg)

        # AC2 truncated package: newer observed_at, declares 2 entries, carries 1, complete=false.
        write_fixture(source_dir, truncated_fixture())
        trunc_preview = export_preview(
            args.bridge_bin, args.spaces_bin, isolated_home, source_dir, "s1", "expense", ["amount", "note"], "2026-12-26T06:34:00Z"
        )
        trunc_pkg = build_package(trunc_preview)
        if trunc_pkg["source_instance"] != main_pkg["source_instance"]:
            raise RuntimeError("Truncated package must share source_instance with main package")
        trunc_pkg["scope"]["complete"] = False
        trunc_pkg["entries"] = trunc_pkg["entries"][:1]
        if trunc_pkg["entry_count"] != 2 or len(trunc_pkg["entries"]) != 1:
            raise RuntimeError("Truncated package shape mismatch")
        manifest["scenarios"]["ac2-truncated"] = write_json(out_dir / "ac2-truncated.json", trunc_pkg)

        # AC3 smuggled package: out-of-scope field from the unselected secret category.
        smuggled_pkg = json.loads(json.dumps(main_pkg, ensure_ascii=False))
        smuggled_pkg["entries"][0]["values"]["body"] = "DO_NOT_LEAK_SMUGGLED"
        recompute_fingerprints(smuggled_pkg)
        if "body" not in smuggled_pkg["entries"][0]["values"]:
            raise RuntimeError("Smuggled field missing")
        manifest["scenarios"]["ac3-smuggled"] = write_json(out_dir / "ac3-smuggled.json", smuggled_pkg)

        # AC5 perf package: 500 selected synthetic records.
        perf_dir = root / "data_perf500"
        write_fixture(perf_dir, perf_fixture(500))
        perf_preview = export_preview(
            args.bridge_bin, args.spaces_bin, isolated_home, perf_dir, "s1", "expense", ["amount", "note"], args.clock
        )
        perf_pkg = build_package(perf_preview)
        if perf_pkg["entry_count"] != 500 or len(perf_pkg["entries"]) != 500:
            raise RuntimeError("Perf package must contain exactly 500 entries")
        if "无关分类绝密标题" in json.dumps(perf_pkg, ensure_ascii=False):
            raise RuntimeError("Perf package leaked secret category")
        manifest["scenarios"]["ac5-500"] = write_json(out_dir / "ac5-500.json", perf_pkg)

    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, ensure_ascii=False, indent=2))
    print("PASS PA-03 synthetic package export via isolated pa-bridge CLI (no real Persona data).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
