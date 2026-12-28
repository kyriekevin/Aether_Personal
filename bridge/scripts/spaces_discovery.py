"""Shared strict-SemVer Spaces binary discovery for isolated bridge, host, and probe scripts.

Precedence:
  1) Explicit CLI `--spaces-bin` (empty string fails explicitly; never falls back)
  2) `PERSONA_SPACES_BIN` environment variable (when non-empty)
  3) Highest strict SemVer (`major.minor.patch`) directory under
     `<realUserHome>/.persona/extensions/installed/spaces/<ver>/bin/spaces-darwin-arm64`
     containing an executable regular file (`S_ISREG` + `X_OK`).

Leading `~` is always expanded against `real_user_home()` (from `pwd.getpwuid`), not `$HOME`.
Never falls back to reading raw `spaces.json` or `~/.persona/extensions/data`.
"""
import os
import pathlib
import pwd
import stat
from typing import Optional, Tuple


def real_user_home() -> pathlib.Path:
    try:
        pw_dir = pwd.getpwuid(os.getuid()).pw_dir
        if pw_dir:
            return pathlib.Path(pw_dir)
    except KeyError:
        pass
    return pathlib.Path.home()


def _expand_tilde_against_real_home(raw: str) -> pathlib.Path:
    if raw == "~":
        return real_user_home()
    if raw.startswith("~/"):
        return real_user_home() / raw[2:]
    return pathlib.Path(raw)


def _is_executable_regular_file(path: pathlib.Path) -> bool:
    try:
        st = os.stat(path)
    except OSError:
        return False
    return stat.S_ISREG(st.st_mode) and os.access(path, os.X_OK)


def parse_semver(name: str) -> Optional[Tuple[int, int, int]]:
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


def resolve_spaces_bin(explicit: Optional[str] = None) -> str:
    if explicit is not None:
        trimmed = str(explicit).strip()
        if not trimmed:
            raise FileNotFoundError("Explicit --spaces-bin path is empty")
        candidate = _expand_tilde_against_real_home(trimmed)
        if not _is_executable_regular_file(candidate):
            raise FileNotFoundError(
                f"Explicit Spaces binary is not an executable regular file: {candidate}"
            )
        return str(candidate.resolve())

    env_bin = os.environ.get("PERSONA_SPACES_BIN", "").strip()
    if env_bin:
        candidate = _expand_tilde_against_real_home(env_bin)
        if not _is_executable_regular_file(candidate):
            raise FileNotFoundError(
                f"PERSONA_SPACES_BIN is not an executable regular file: {candidate}"
            )
        return str(candidate.resolve())

    root = real_user_home() / ".persona" / "extensions" / "installed" / "spaces"
    try:
        entries = list(root.iterdir())
    except OSError as exc:
        raise FileNotFoundError(
            f"Installed Spaces directory is missing or unreadable ({root}); "
            "install the Spaces extension or pass --spaces-bin / PERSONA_SPACES_BIN"
        ) from exc

    best_ver: Optional[Tuple[int, int, int]] = None
    best_path: Optional[pathlib.Path] = None
    for entry in entries:
        if not entry.is_dir():
            continue
        ver = parse_semver(entry.name)
        if ver is None:
            continue
        candidate = entry / "bin" / "spaces-darwin-arm64"
        if _is_executable_regular_file(candidate):
            if best_ver is None or ver > best_ver:
                best_ver = ver
                best_path = candidate

    if best_path is None:
        raise FileNotFoundError(
            f"No executable installed Spaces binary found under {root}; "
            "install the Spaces extension or pass --spaces-bin / PERSONA_SPACES_BIN"
        )
    return str(best_path.resolve())
