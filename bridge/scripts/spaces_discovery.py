"""Shared strict-SemVer Spaces binary discovery for isolated bridge scripts.

Precedence:
  1) Explicit CLI `--spaces-bin`
  2) `PERSONA_SPACES_BIN` environment variable (when non-empty)
  3) Highest strict SemVer (`major.minor.patch`) directory under
     `<realUserHome>/.persona/extensions/installed/spaces/<ver>/bin/spaces-darwin-arm64`
     containing an executable regular file.

Never falls back to reading raw `spaces.json` or `~/.persona/extensions/data`.
"""
import os
import pathlib
import pwd
from typing import Mapping, Optional, Tuple


def real_user_home() -> pathlib.Path:
    try:
        pw_dir = pwd.getpwuid(os.getuid()).pw_dir
        if pw_dir:
            return pathlib.Path(pw_dir)
    except KeyError:
        pass
    return pathlib.Path.home()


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


def discover_installed_spaces_bin(installed_root: Optional[pathlib.Path] = None) -> Optional[str]:
    root = installed_root if installed_root is not None else (
        real_user_home() / ".persona" / "extensions" / "installed" / "spaces"
    )
    if not root.is_dir():
        return None
    best_ver: Optional[Tuple[int, int, int]] = None
    best_path: Optional[str] = None
    for entry in root.iterdir():
        if not entry.is_dir():
            continue
        ver = parse_semver(entry.name)
        if ver is None:
            continue
        candidate = entry / "bin" / "spaces-darwin-arm64"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            if best_ver is None or ver > best_ver:
                best_ver = ver
                best_path = str(candidate)
    return best_path


def resolve_spaces_bin(
    explicit: Optional[str] = None,
    env: Optional[Mapping[str, str]] = None,
    installed_root: Optional[pathlib.Path] = None,
) -> str:
    if explicit is not None and explicit.strip():
        return os.path.abspath(os.path.expanduser(explicit.strip()))
    source_env = os.environ if env is None else env
    env_bin = (source_env.get("PERSONA_SPACES_BIN") or "").strip()
    if env_bin:
        return os.path.abspath(os.path.expanduser(env_bin))
    discovered = discover_installed_spaces_bin(installed_root=installed_root)
    if discovered:
        return discovered
    root = installed_root if installed_root is not None else (
        real_user_home() / ".persona" / "extensions" / "installed" / "spaces"
    )
    raise FileNotFoundError(
        f"No executable installed Spaces binary found under {root}; "
        "install the Spaces extension or pass --spaces-bin / PERSONA_SPACES_BIN"
    )
