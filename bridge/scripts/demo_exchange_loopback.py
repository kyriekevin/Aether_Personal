#!/usr/bin/env python3
"""
PA-24 Real Cross-Process Mac `pa-bridge` CLI <-> iOS Simulator `Personal.app` Loopback E2E Demo.

Proves byte-for-byte CryptoKit ChaChaPoly + HKDF<SHA256> + HMAC<SHA256> + PA-03 SpacePackage
interoperability between the real compiled macOS `pa-bridge` binary and the real running
`Personal.app` inside iOS Simulator over strictly-loopback 127.0.0.1 TCP.

Synthetic data ONLY; never touches ~/.persona or any public network host.
"""

import argparse
import json
import os
import socket
import subprocess
import sys
import tempfile
import time


def find_free_loopback_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def write_synthetic_dataset(path: str, observed_at: str, titles: list[str]) -> None:
    entries = []
    for idx, title in enumerate(titles, start=1):
        entries.append(
            {
                "id": f"dev-e2e-{idx:03d}",
                "category_key": "device",
                "title": title,
                "status": "在用",
                "phase": "doing",
                "values": {
                    "model": f"M4 Pro #{idx}",
                    "serial": f"SN-E2E-{idx:03d}",
                    "purchased_on": "2025-05-01",
                    "note": f"Mac CLI 跨进程加密刷新合成条目 #{idx}",
                    "secret_unselected": "MUST-NOT-LEAK",
                },
                "created": observed_at,
                "updated": observed_at,
            }
        )
    entries.extend(
        [
            {
                "id": "health-e2e-001",
                "category_key": "health",
                "title": "未选健康记录",
                "status": "已记",
                "phase": "done",
                "values": {"sleep_hours": 7, "heart_rate": 60},
            },
            {
                "id": "finance-e2e-001",
                "category_key": "finance",
                "title": "未选财务账单",
                "status": "已入账",
                "phase": "done",
                "values": {"amount_cents": 88800, "card_last4": "4321"},
            },
        ]
    )
    payload = {
        "source_instance": "paired-mac/pa24/real-cli-e2e",
        "space_id": "life-synth-e2e",
        "space_name": "合成生活空间（跨进程联调）",
        "observed_at": observed_at,
        "categories": [
            {
                "category_key": "device",
                "category_name": "数码设备",
                "kind": "business",
                "fields": ["model", "note", "purchased_on", "serial", "secret_unselected"],
            },
            {
                "category_key": "health",
                "category_name": "健康睡眠",
                "kind": "business",
                "fields": ["sleep_hours", "heart_rate"],
            },
            {
                "category_key": "finance",
                "category_name": "财务账单",
                "kind": "business",
                "fields": ["amount_cents", "card_last4"],
            },
        ],
        "entries": entries,
    }
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)


def run_bridge(bridge_bin: str, args: list[str]) -> tuple[int, str, str]:
    proc = subprocess.run(
        [bridge_bin] + args,
        capture_output=True,
        text=True,
        timeout=30,
    )
    return proc.returncode, proc.stdout, proc.stderr


def wait_port_open(port: int, timeout_s: float = 15.0) -> bool:
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.2)
    return False


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--sim-udid", required=True)
    parser.add_argument("--app-path", required=True)
    parser.add_argument("--bundle-id", default="local.personal.app")
    args = parser.parse_args()

    peer_id = "mac-e2e-cli-01"
    peer_name = "合成 MacBook Pro"
    recipient_id = "iphone-sim-e2e"
    secret = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
    port = find_free_loopback_port()

    with tempfile.TemporaryDirectory(prefix="pa24-loopback-e2e-") as tmpdir:
        store_path = os.path.join(tmpdir, "e2e.sqlite")
        ds_v1 = os.path.join(tmpdir, "dataset_v1.json")
        env_v1 = os.path.join(tmpdir, "envelope_v1.json")
        write_synthetic_dataset(
            ds_v1,
            "2026-12-26T04:34:00Z",
            ["MacBook Pro 14（跨进程合成）", "Studio Display（跨进程合成）"],
        )

        # 1. Install and launch Personal.app in Simulator listening on 127.0.0.1:<port>
        subprocess.run(["xcrun", "simctl", "terminate", args.sim_udid, args.bundle_id], check=False, capture_output=True)
        subprocess.run(["xcrun", "simctl", "install", args.sim_udid, args.app_path], check=True)
        launch_cmd = [
            "xcrun",
            "simctl",
            "launch",
            args.sim_udid,
            args.bundle_id,
            "--personal-store-path",
            store_path,
            "--personal-reset-store",
            "--personal-fixed-clock",
            "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz",
            "Asia/Shanghai",
            "--personal-exchange-enable",
            "--personal-exchange-recipient-id",
            recipient_id,
            "--personal-exchange-demo-pair",
            f"{peer_id}:{peer_name}:{secret}",
            "--personal-exchange-listen-port",
            str(port),
        ]
        subprocess.run(launch_cmd, check=True, capture_output=True, text=True)
        try:
            assert wait_port_open(port), f"iOS Simulator app did not open 127.0.0.1:{port}"
            print(f"[STEP 1] iOS Simulator Personal.app listening on 127.0.0.1:{port} (paired with {peer_id})")

            # 2. Prepare encrypted single-category envelope with real macOS pa-bridge binary
            rc, out, err = run_bridge(
                args.bridge_bin,
                [
                    "exchange-prepare",
                    "--dataset",
                    ds_v1,
                    "--category",
                    "device",
                    "--allow-fields",
                    "model,note,purchased_on,serial",
                    "--peer-device-id",
                    peer_id,
                    "--peer-name",
                    peer_name,
                    "--recipient-device-id",
                    recipient_id,
                    "--pairing-secret",
                    secret,
                    "--version",
                    "1",
                    "--batch-id",
                    "e2e-batch-v1",
                    "--out",
                    env_v1,
                    "--format",
                    "json",
                ],
            )
            assert rc == 0, f"exchange-prepare failed: rc={rc}, stderr={err}"
            with open(env_v1, "r", encoding="utf-8") as f:
                raw_env = f.read()
            assert "sleep_hours" not in raw_env and "card_last4" not in raw_env and "MUST-NOT-LEAK" not in raw_env
            assert "MacBook Pro 14（跨进程合成）" not in raw_env, "Plaintext must be encrypted on wire"
            print("[STEP 2] pa-bridge exchange-prepare sealed single-category device envelope (zero health/finance/plaintext on wire)")

            # 3. Simulate mid-stream interrupted transfer (--truncate-bytes 40) -> receiver rejects cleanly!
            rc_trunc, out_trunc, _ = run_bridge(
                args.bridge_bin,
                [
                    "exchange-send",
                    "--host",
                    "127.0.0.1",
                    "--port",
                    str(port),
                    "--envelope",
                    env_v1,
                    "--truncate-bytes",
                    "40",
                    "--format",
                    "json",
                ],
            )
            assert rc_trunc != 0, f"Truncated send should fail, got rc=0 out={out_trunc}"
            print(f"[STEP 3] Mid-stream interrupted send (40 bytes) cleanly rejected by iOS Simulator (rc={rc_trunc})")

            # 4. Retry exact same batch cleanly over 127.0.0.1 -> iOS Simulator decrypts + PA-03 validates + stages for owner approval!
            rc_send, out_send, err_send = run_bridge(
                args.bridge_bin,
                [
                    "exchange-send",
                    "--host",
                    "127.0.0.1",
                    "--port",
                    str(port),
                    "--envelope",
                    env_v1,
                    "--format",
                    "json",
                ],
            )
            assert rc_send == 0, f"exchange-send retry failed: rc={rc_send} out={out_send} err={err_send}"
            ack = json.loads(out_send)
            assert ack["status"] == "staged_for_approval", f"Unexpected ack: {ack}"
            assert ack["transfer_batch_id"] == "e2e-batch-v1"
            assert ack["package_version"] == 1
            print(f"[STEP 4] Real Mac pa-bridge -> iOS Simulator loopback transfer succeeded: {json.dumps(ack, ensure_ascii=False)}")

            # 5. Public host attempt refused immediately by Mac pa-bridge (exit code 12)
            rc_pub, _, _ = run_bridge(
                args.bridge_bin,
                [
                    "exchange-send",
                    "--host",
                    "example.com",
                    "--port",
                    "443",
                    "--envelope",
                    env_v1,
                    "--format",
                    "json",
                ],
            )
            assert rc_pub == 12, f"Expected access_denied (12) for public host, got {rc_pub}"
            print("[STEP 5] Public host (example.com) refused immediately with exit code 12 (access_denied)")

            # 6. Revoke peer on receiver and verify real Mac CLI send is rejected with device_revoked!
            subprocess.run(["xcrun", "simctl", "terminate", args.sim_udid, args.bundle_id], check=False, capture_output=True)
            port_revoked = find_free_loopback_port()
            revoke_launch_cmd = [
                "xcrun",
                "simctl",
                "launch",
                args.sim_udid,
                args.bundle_id,
                "--personal-store-path",
                store_path,
                "--personal-fixed-clock",
                "2026-12-26T12:34:00+08:00",
                "--personal-fixed-tz",
                "Asia/Shanghai",
                "--personal-exchange-enable",
                "--personal-exchange-recipient-id",
                recipient_id,
                "--personal-exchange-demo-revoke",
                peer_id,
                "--personal-exchange-listen-port",
                str(port_revoked),
            ]
            subprocess.run(revoke_launch_cmd, check=True, capture_output=True, text=True)
            assert wait_port_open(port_revoked), f"iOS Simulator app did not reopen on 127.0.0.1:{port_revoked}"
            rc_rev, out_rev, _ = run_bridge(
                args.bridge_bin,
                [
                    "exchange-send",
                    "--host",
                    "127.0.0.1",
                    "--port",
                    str(port_revoked),
                    "--envelope",
                    env_v1,
                    "--format",
                    "json",
                ],
            )
            assert rc_rev != 0, f"Revoked device send must fail, got rc=0 out={out_rev}"
            rev_ack = json.loads(out_rev)
            assert rev_ack["status"] == "rejected" and rev_ack["code"] == "device_revoked", f"Unexpected revoke ack: {rev_ack}"
            print(f"[STEP 6] Real Mac pa-bridge -> revoked iOS Simulator cleanly rejected: {json.dumps(rev_ack, ensure_ascii=False)}")

            print("PASS PA-24 real Mac pa-bridge CLI <-> iOS Simulator loopback E2E")
            return 0
        finally:
            subprocess.run(["xcrun", "simctl", "terminate", args.sim_udid, args.bundle_id], check=False, capture_output=True)


if __name__ == "__main__":
    sys.exit(main())
