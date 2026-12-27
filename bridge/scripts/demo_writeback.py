#!/usr/bin/env python3
"""AC4 replayable isolated writeback demo for PA-27 against the real installed Spaces binary.

Uses ONLY freshly created synthetic fixture copies inside a temporary directory, an isolated
HOME, and a transparent stdio wire tap. It demonstrates:
  - single-field diff preview (read-only) and zero-write cancel
  - shared-target refusal (unconditional entity_write stays preview-only)
  - explicit confirm on a one-time exclusive copy with independent before/after query
  - replay of the same confirm request without resending the write
  - separate confirmed compensating write (undo) that never calls delete
  - refusals: source changed before confirm, managed field, missing permission
"""
import argparse
import json
import os
import pathlib
import tempfile

from demo_replay import DEFAULT_SPACES_BIN, make_wire_tap, run_cli, sha256_file


def write_json(path: pathlib.Path, obj) -> str:
    path.write_bytes(json.dumps(obj, ensure_ascii=False, sort_keys=True).encode("utf-8"))
    return sha256_file(path)


def read_wire(path: pathlib.Path):
    if not path.exists():
        return []
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        out.append(json.loads(line))
    return out


def tool_calls(wire_lines):
    calls = []
    for msg in wire_lines:
        if msg.get("method") == "tools/call":
            params = msg.get("params", {})
            calls.append((params.get("name", ""), params.get("arguments", {})))
    return calls


def entity_write_calls(wire_lines):
    return [args for name, args in tool_calls(wire_lines) if name == "entity_write"]


def writeback_fixture():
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


def managed_fixture():
    return {
        "format": 1,
        "seq": 3,
        "spaces": [
            {
                "id": "s1",
                "name": "合成行程",
                "types": [
                    {
                        "key": "trip",
                        "name": "旅行",
                        "props": [
                            {"key": "summary", "name": "简介", "kind": "text"},
                            {"key": "stops", "name": "日程数", "kind": "rollup", "via": "plan.trip", "op": "count"},
                        ],
                        "flow": [
                            {"name": "想去", "phase": "todo"},
                            {"name": "已去", "phase": "done"},
                        ],
                    },
                    {
                        "key": "plan",
                        "name": "日程",
                        "props": [
                            {"key": "trip", "name": "旅行", "kind": "relation", "target": "trip", "back": "日程"},
                            {"key": "note", "name": "备注", "kind": "text"},
                            {"key": "booking_calendar", "name": "日历链接", "kind": "text"},
                            {"key": "trip_split_group", "name": "分摊组", "kind": "text"},
                        ],
                        "flow": [
                            {"name": "待定", "phase": "todo"},
                            {"name": "已定", "phase": "done"},
                        ],
                    },
                ],
                "entities": [
                    {
                        "id": "t1",
                        "type": "trip",
                        "title": "合成旅行",
                        "status": "想去",
                        "values": {"summary": "合成"},
                        "created": "2026-12-26T04:34:00Z",
                        "updated": "2026-12-26T04:34:00Z",
                    },
                    {
                        "id": "p1",
                        "type": "plan",
                        "title": "合成日程",
                        "status": "已定",
                        "values": {"trip": ["t1"], "note": "旧", "booking_calendar": "cal-1", "trip_split_group": "group-1"},
                        "created": "2026-12-26T04:34:00Z",
                        "updated": "2026-12-26T04:34:00Z",
                    },
                ],
            }
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--spaces-bin", default=DEFAULT_SPACES_BIN)
    parser.add_argument("--evidence-dir", default=None)
    args = parser.parse_args()
    args.bridge_bin = os.path.abspath(args.bridge_bin)
    args.spaces_bin = os.path.abspath(args.spaces_bin)

    if not os.path.isfile(args.bridge_bin):
        raise SystemExit("Bridge binary not found: " + args.bridge_bin)
    if not os.path.isfile(args.spaces_bin):
        raise SystemExit("Spaces binary not found: " + args.spaces_bin)

    evidence_dir = pathlib.Path(args.evidence_dir) if args.evidence_dir else None
    if evidence_dir:
        evidence_dir.mkdir(parents=True, exist_ok=True)

    transcript = []
    hash_proofs = []
    before_entities = {}
    after_entities = {}
    undo_entities = {}

    with tempfile.TemporaryDirectory(prefix="pa27-replay-") as root_str:
        root = pathlib.Path(root_str)
        home_dir = root / "isolated_home"
        home_dir.mkdir()
        tap_dir = root / "tap"
        tap_dir.mkdir()
        wire_log = root / "wire_outbound.jsonl"
        tap_bin = make_wire_tap(tap_dir, args.spaces_bin, wire_log)

        def run_case(label, cli_args, data_dir):
            rc, out, err = run_cli(args.bridge_bin, cli_args, home_dir, data_dir)
            transcript.append({
                "case": label,
                "command": ["pa-bridge"] + [a.replace(str(root), "<ISOLATED_TMP>") for a in cli_args],
                "exit_code": rc,
                "stdout": out,
                "stderr": err,
            })
            return rc, out, err

        def parse_json(out):
            return json.loads(out)

        # ---- Success fixture: before/readback, cancel, shared refusal, confirm, replay, undo ----
        success_dir = root / "data_success"
        success_dir.mkdir()
        success_file = success_dir / "spaces.json"
        success_before_hash = write_json(success_file, writeback_fixture())

        rc, out, err = run_case(
            "lookup_before",
            ["lookup", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--format", "json"],
            success_dir,
        )
        assert rc == 0, "lookup_before failed: " + out + err
        before_entities["e2"] = parse_json(out)["entity"]
        assert before_entities["e2"]["values"]["note"] == "周六地铁前午饭"

        rc, out, err = run_case(
            "lookup_sibling_before",
            ["lookup", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e3", "--allow", "s1:expense", "--format", "json"],
            success_dir,
        )
        assert rc == 0, "lookup_sibling_before failed: " + out + err
        sibling_before = parse_json(out)["entity"]

        rc, out, err = run_case(
            "write_preview_text",
            ["write-preview", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--field", "note",
             "--value", "周六地铁前午饭（已核对）", "--clock", "2026-12-26T04:34:00Z", "--format", "text"],
            success_dir,
        )
        assert rc == 0, "write_preview_text failed: " + out + err
        assert "仅预览" in out and "旧值" in out and "新值" in out
        assert "DO_NOT_LEAK" not in out and "无关分类绝密标题" not in out

        proposal = root / "proposal.json"
        rc, out, err = run_case(
            "write_preview",
            ["write-preview", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--field", "note",
             "--value", "周六地铁前午饭（已核对）", "--clock", "2026-12-26T04:34:00Z",
             "--out", str(proposal), "--format", "json"],
            success_dir,
        )
        assert rc == 0, "write_preview failed: " + out + err
        preview = parse_json(out)
        assert preview["mode"] == "single_field_diff_preview"
        assert preview["status"] == "preview_only"
        assert preview["write_performed"] is False
        assert preview["old_value"] == "周六地铁前午饭"
        assert preview["new_value"] == "周六地铁前午饭（已核对）"
        assert preview["write_capability"]["conditional_write_supported"] is False
        assert preview["write_capability"]["shared_write_supported"] is False
        assert preview["write_capability"]["requires_exclusive_test_copy"] is True
        assert preview["preview_digest"]
        assert sha256_file(success_file) == success_before_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 0

        rc, out, err = run_case(
            "write_cancel",
            ["write-cancel", "--data", str(success_dir), "--proposal", str(proposal), "--format", "json"],
            success_dir,
        )
        assert rc == 0, "write_cancel failed: " + out + err
        cancel = parse_json(out)
        assert cancel["status"] == "canceled" and cancel["write_calls_sent"] == 0
        assert cancel["write_attempted"] is False
        assert sha256_file(success_file) == success_before_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 0

        rc, out, err = run_case(
            "shared_target_refused_without_exclusive_flag",
            ["write-confirm", "--data", str(success_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(proposal), "--allow", "s1:expense", "--confirm", "--format", "json"],
            success_dir,
        )
        assert rc == 23, "shared target expected exit 23, got %s: %s" % (rc, out)
        shared_err = parse_json(out)["error"]
        assert shared_err["code"] == "exclusive_copy_required"
        assert shared_err["detail"] == "unconditional_write_shared_target_preview_only"
        assert sha256_file(success_file) == success_before_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 0

        receipt_path = root / "receipt.json"
        rc, out, err = run_case(
            "write_confirm",
            ["write-confirm", "--data", str(success_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(proposal), "--allow", "s1:expense", "--confirm", "--exclusive-test-copy",
             "--clock", "2026-12-26T04:35:00Z", "--out", str(receipt_path), "--format", "json"],
            success_dir,
        )
        assert rc == 0, "write_confirm failed: " + out + err
        receipt = parse_json(out)
        assert receipt["status"] == "verified" and receipt["verified"] is True
        assert receipt["write_calls_sent"] == 1 and receipt["retried"] is False
        assert receipt["write_arguments"] == {"space": "s1", "id": "e2", "values": {"note": "周六地铁前午饭（已核对）"}}
        assert receipt["readback"]["changed_fields"] == ["note"]
        assert receipt["readback"]["only_target_field_changed"] is True
        assert receipt["readback"]["matches_expected"] is True
        success_after_confirm_hash = sha256_file(success_file)
        assert success_after_confirm_hash != success_before_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 1

        rc, out, err = run_case(
            "lookup_after",
            ["lookup", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--format", "json"],
            success_dir,
        )
        assert rc == 0, "lookup_after failed: " + out + err
        after_entities["e2"] = parse_json(out)["entity"]
        assert after_entities["e2"]["values"]["note"] == "周六地铁前午饭（已核对）"
        assert after_entities["e2"]["values"]["amount"] == 286
        readback_entity = receipt["readback"]["entity"]
        for key in ("id", "type", "title", "status", "phase", "values", "created", "updated"):
            assert after_entities["e2"][key] == readback_entity[key], "receipt readback != independent query on " + key
        assert after_entities["e2"]["title"] == before_entities["e2"]["title"]
        assert after_entities["e2"]["status"] == before_entities["e2"]["status"]
        assert after_entities["e2"]["created"] == before_entities["e2"]["created"]

        rc, out, err = run_case(
            "lookup_sibling_after",
            ["lookup", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e3", "--allow", "s1:expense", "--format", "json"],
            success_dir,
        )
        assert rc == 0, "lookup_sibling_after failed: " + out + err
        sibling_after = parse_json(out)["entity"]
        assert sibling_after["values"] == sibling_before["values"]

        rc, out, err = run_case(
            "replay_confirm_same_request",
            ["write-confirm", "--data", str(success_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(proposal), "--allow", "s1:expense", "--confirm", "--exclusive-test-copy",
             "--format", "json"],
            success_dir,
        )
        assert rc == 0, "replay confirm failed: " + out + err
        replay = parse_json(out)
        assert replay["status"] == "already_applied" and replay["verified"] is True
        assert replay["write_attempted"] is False and replay["write_calls_sent"] == 0
        assert replay["retried"] is False
        assert replay["preview_digest"] == receipt["preview_digest"]
        assert sha256_file(success_file) == success_after_confirm_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 1

        comp_proposal = root / "comp_proposal.json"
        rc, out, err = run_case(
            "write_compensate_preview",
            ["write-compensate", "--data", str(success_dir), "--spaces-bin", str(tap_bin),
             "--receipt", str(receipt_path), "--allow", "s1:expense", "--out", str(comp_proposal), "--format", "json"],
            success_dir,
        )
        assert rc == 0, "write_compensate failed: " + out + err
        comp = parse_json(out)
        assert comp["mode"] == "single_field_diff_preview" and comp["status"] == "preview_only"
        assert comp["old_value"] == "周六地铁前午饭（已核对）"
        assert comp["new_value"] == "周六地铁前午饭"
        assert comp["compensation_of"] == receipt["preview_digest"]
        assert comp["preview_digest"] != receipt["preview_digest"]
        assert sha256_file(success_file) == success_after_confirm_hash
        assert len(entity_write_calls(read_wire(wire_log))) == 1

        rc, out, err = run_case(
            "compensate_confirm",
            ["write-confirm", "--data", str(success_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(comp_proposal), "--allow", "s1:expense", "--confirm", "--exclusive-test-copy",
             "--format", "json"],
            success_dir,
        )
        assert rc == 0, "compensate confirm failed: " + out + err
        comp_receipt = parse_json(out)
        assert comp_receipt["status"] == "verified" and comp_receipt["write_calls_sent"] == 1
        assert comp_receipt["readback"]["changed_fields"] == ["note"]
        assert comp_receipt["write_arguments"] == {"space": "s1", "id": "e2", "values": {"note": "周六地铁前午饭"}}
        assert len(entity_write_calls(read_wire(wire_log))) == 2

        rc, out, err = run_case(
            "lookup_after_compensation",
            ["lookup", "--data", str(success_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--format", "json"],
            success_dir,
        )
        assert rc == 0, "lookup_after_compensation failed: " + out + err
        undo_entities["e2"] = parse_json(out)["entity"]
        assert undo_entities["e2"]["values"]["note"] == "周六地铁前午饭"
        assert undo_entities["e2"]["values"]["amount"] == 286

        hash_proofs.append({
            "fixture": "data_success/spaces.json",
            "sha256_before_confirm": success_before_hash,
            "sha256_after_confirm": success_after_confirm_hash,
            "unchanged_by_preview_cancel_and_shared_refusal": True,
            "changed_by_single_exclusive_confirm": True,
            "unchanged_by_replay_and_compensation_preview": True,
            "after_compensation_sha256": sha256_file(success_file),
            "note_restored_by_independent_lookup": True,
        })

        # ---- Refusal: source changed before confirm ----
        conflict_dir = root / "data_conflict"
        conflict_dir.mkdir()
        conflict_file = conflict_dir / "spaces.json"
        write_json(conflict_file, writeback_fixture())
        conflict_proposal = root / "conflict_proposal.json"
        rc, out, err = run_case(
            "conflict_preview",
            ["write-preview", "--data", str(conflict_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--field", "note",
             "--value", "不应覆盖他人编辑", "--out", str(conflict_proposal), "--format", "json"],
            conflict_dir,
        )
        assert rc == 0, "conflict preview failed: " + out + err
        tampered = writeback_fixture()
        tampered["spaces"][0]["entities"][0]["values"]["note"] = "外部改写"
        tampered_hash = write_json(conflict_file, tampered)
        writes_before = len(entity_write_calls(read_wire(wire_log)))
        rc, out, err = run_case(
            "conflict_source_changed_confirm",
            ["write-confirm", "--data", str(conflict_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(conflict_proposal), "--allow", "s1:expense", "--confirm",
             "--exclusive-test-copy", "--format", "json"],
            conflict_dir,
        )
        assert rc == 18, "conflict confirm expected exit 18, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["code"] == "preview_conflict"
        assert parse_json(out)["error"]["detail"] == "source_changed_before_confirm"
        assert sha256_file(conflict_file) == tampered_hash
        assert len(entity_write_calls(read_wire(wire_log))) == writes_before
        hash_proofs.append({
            "fixture": "data_conflict/spaces.json",
            "sha256_before_confirm": tampered_hash,
            "sha256_after_refused_confirm": sha256_file(conflict_file),
            "unchanged": True,
            "reason": "preview_conflict source_changed_before_confirm",
        })

        # ---- Refusal: managed fields (rollup + managed link field) ----
        managed_dir = root / "data_managed"
        managed_dir.mkdir()
        managed_file = managed_dir / "spaces.json"
        managed_hash_before = write_json(managed_file, managed_fixture())
        writes_before = len(entity_write_calls(read_wire(wire_log)))
        rc, out, err = run_case(
            "managed_rollup_refused",
            ["write-preview", "--data", str(managed_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "trip", "--id", "t1", "--allow", "s1:trip", "--field", "stops",
             "--value", "99", "--format", "json"],
            managed_dir,
        )
        assert rc == 19, "rollup expected exit 19, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["detail"] == "managed_field:rollup"
        rc, out, err = run_case(
            "managed_link_field_refused",
            ["write-preview", "--data", str(managed_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "plan", "--id", "p1", "--allow", "s1:plan", "--field", "booking_calendar",
             "--value", "cal-tampered", "--format", "json"],
            managed_dir,
        )
        assert rc == 19, "managed link expected exit 19, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["detail"] == "managed_field"
        rc, out, err = run_case(
            "managed_split_field_refused",
            ["write-preview", "--data", str(managed_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "plan", "--id", "p1", "--allow", "s1:plan", "--field", "trip_split_group",
             "--value", "tampered", "--format", "json"],
            managed_dir,
        )
        assert rc == 19, "managed split field expected exit 19, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["detail"] == "managed_field"
        rc, out, err = run_case(
            "relation_field_refused",
            ["write-preview", "--data", str(managed_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "plan", "--id", "p1", "--allow", "s1:plan", "--field", "trip",
             "--value-json", '["t1"]', "--format", "json"],
            managed_dir,
        )
        assert rc == 19, "relation expected exit 19, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["detail"] == "unsupported_field_kind"
        assert sha256_file(managed_file) == managed_hash_before
        assert len(entity_write_calls(read_wire(wire_log))) == writes_before
        hash_proofs.append({
            "fixture": "data_managed/spaces.json",
            "sha256_before": managed_hash_before,
            "sha256_after_refusals": sha256_file(managed_file),
            "unchanged": True,
            "reason": "managed rollup/booking_calendar and relation fields refused",
        })

        # ---- Refusal: missing permission (missing --allow and OS chmod 000) ----
        perm_dir = root / "data_permission"
        perm_dir.mkdir()
        perm_file = perm_dir / "spaces.json"
        perm_hash_before = write_json(perm_file, writeback_fixture())
        perm_proposal = root / "perm_proposal.json"
        rc, out, err = run_case(
            "permission_preview",
            ["write-preview", "--data", str(perm_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
             "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--field", "note",
             "--value", "缺权限不写", "--out", str(perm_proposal), "--format", "json"],
            perm_dir,
        )
        assert rc == 0, "permission preview failed: " + out + err
        writes_before = len(entity_write_calls(read_wire(wire_log)))
        rc, out, err = run_case(
            "permission_missing_allow_confirm",
            ["write-confirm", "--data", str(perm_dir), "--spaces-bin", str(tap_bin),
             "--proposal", str(perm_proposal), "--confirm", "--exclusive-test-copy", "--format", "json"],
            perm_dir,
        )
        assert rc == 12, "missing allow expected exit 12, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["code"] == "access_denied"
        assert sha256_file(perm_file) == perm_hash_before
        os.chmod(perm_file, 0o000)
        try:
            rc, out, err = run_case(
                "permission_os_denied_preview",
                ["write-preview", "--data", str(perm_dir), "--spaces-bin", str(tap_bin), "--space", "s1",
                 "--category", "expense", "--id", "e2", "--allow", "s1:expense", "--field", "note",
                 "--value", "操作系统拒绝", "--format", "json"],
                perm_dir,
            )
        finally:
            os.chmod(perm_file, 0o600)
        assert rc == 12, "chmod 000 expected exit 12, got %s: %s" % (rc, out)
        assert parse_json(out)["error"]["code"] == "access_denied"
        assert sha256_file(perm_file) == perm_hash_before
        assert len(entity_write_calls(read_wire(wire_log))) == writes_before
        hash_proofs.append({
            "fixture": "data_permission/spaces.json",
            "sha256_before": perm_hash_before,
            "sha256_after_refusals": sha256_file(perm_file),
            "unchanged": True,
            "reason": "missing --allow and OS chmod 000 both access_denied with zero writes",
        })

        # ---- External wire proof ----
        wire_lines = read_wire(wire_log)
        calls = tool_calls(wire_lines)
        tool_counts = {}
        for name, _ in calls:
            tool_counts[name] = tool_counts.get(name, 0) + 1
        writes = entity_write_calls(wire_lines)
        assert len(writes) == 2, "expected exactly 2 entity_write calls, got %d" % len(writes)
        assert writes[0] == {"space": "s1", "id": "e2", "values": {"note": "周六地铁前午饭（已核对）"}}
        assert writes[1] == {"space": "s1", "id": "e2", "values": {"note": "周六地铁前午饭"}}
        assert "delete" not in tool_counts
        assert set(tool_counts.keys()).issubset({"schema", "query", "entity_write"})
        for w in writes:
            assert set(w.keys()) == {"space", "id", "values"}
            assert set(w["values"].keys()) == {"note"}

        proof = {
            "permission_status": {
                "isolated_temp_synthetic_write": "granted by PA-27 ticket red lines; executed in temp copy only",
                "real_production_write": "blocked (not requested; out of scope for PA-27)",
                "missing_permission_cases": "refused with access_denied exit 12; zero writes",
            },
            "total_outbound_jsonrpc_messages": len(wire_lines),
            "tool_counts": tool_counts,
            "entity_write_calls": writes,
            "exact_write_count": len(writes),
            "delete_called": False,
            "only_schema_query_entity_write_called": True,
            "fixture_sha256_proofs": hash_proofs,
            "before_entities": before_entities,
            "after_entities": after_entities,
            "after_compensation_entities": undo_entities,
            "sibling_unchanged": sibling_after["values"] == sibling_before["values"],
            "receipt_matches_independent_query": True,
        }

        if evidence_dir:
            (evidence_dir / "ac4_writeback_transcript.json").write_text(
                json.dumps(transcript, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
            )
            (evidence_dir / "ac4_writeback_wire_outbound.jsonl").write_text(
                "\n".join(json.dumps(m, ensure_ascii=False) for m in wire_lines) + "\n", encoding="utf-8"
            )
            (evidence_dir / "ac4_writeback_proof.json").write_text(
                json.dumps(proof, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
            )
            samples = []
            for entry in transcript:
                samples.append("=== %s (exit=%s) ===" % (entry["case"], entry["exit_code"]))
                samples.append("CMD: " + " ".join(entry["command"]))
                samples.append(entry["stdout"].rstrip())
                samples.append("")
            (evidence_dir / "ac4_writeback_cli_samples.txt").write_text("\n".join(samples), encoding="utf-8")

        print(json.dumps(proof, ensure_ascii=False, indent=2))
        print("PASS AC4 writeback isolated-HOME real-package replay: 2 exact entity_write calls, 0 delete, all refusals zero-write.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
