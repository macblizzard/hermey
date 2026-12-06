#!/usr/bin/env python3
"""soul-sync — keep one fleet-wide base prompt identical across every bot.

The base text lives in fleet-base.md beside this script. It is written as a
managed block at the TOP of each SOUL.md, between two markers. Everything after
the end marker is that bot's own role and personality: never touched.

Idempotent, safe on every engine start and after a bot is created.

  soul-sync.py            apply
  soul-sync.py --check    report drift, change nothing
  soul-sync.py --diff P   show the change for one profile
"""
from __future__ import annotations
import argparse
import os
import sys
from pathlib import Path

START = "<!-- fleet-base:start — managed by soul-sync, edits here are overwritten -->"
END = "<!-- fleet-base:end -->"
HERE = Path(__file__).resolve().parent
BASE = Path(os.environ.get("SOUL_BASE_FILE") or HERE / "fleet-base.md")
HOME = Path(os.environ.get("HERMES_HOME") or "/root/.hermes")


def resolve_home() -> Path:
    """The engine home holding profiles/, not a profile-scoped HERMES_HOME."""
    for key in ("SOUL_HOME", "HERMES_ENGINE_HOME"):
        val = os.environ.get(key)
        if val:
            return Path(val)
    env = os.environ.get("HERMES_HOME")
    if env:
        p = Path(env)
        if (p / "profiles").is_dir():
            return p
        if p.parent.name == "profiles":
            return p.parent.parent
    return HOME


def base_text() -> str:
    return BASE.read_text(encoding="utf-8").rstrip("\n")


def block() -> str:
    return f"{START}\n{base_text()}\n{END}\n"


def merge(current: str, blk: str) -> str:
    """Base block on top, the bot's own content (minus any old block) below."""
    if START in current and END in current:
        head = current.split(START, 1)[0]
        tail = current.split(END, 1)[1]
        rest = (head + tail).strip("\n")
    else:
        rest = current.strip("\n")
    return blk + ("\n" + rest + "\n" if rest else "")


def targets(home: Path) -> list[Path]:
    out: list[Path] = []
    root_soul = home / "SOUL.md"
    if root_soul.is_file():
        out.append(root_soul)
    prof_dir = home / "profiles"
    if prof_dir.is_dir():
        for d in sorted(prof_dir.iterdir()):
            if d.is_dir() and (d / "SOUL.md").is_file():
                out.append(d / "SOUL.md")
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--diff", metavar="PROFILE")
    args = ap.parse_args()

    if not BASE.is_file():
        print(f"soul-sync: missing {BASE}", file=sys.stderr)
        return 1
    blk = block()
    home = resolve_home()
    drift, applied = [], 0

    for soul in targets(home):
        cur = soul.read_text(encoding="utf-8")
        new = merge(cur, blk)
        if new == cur:
            continue
        name = soul.parent.name if soul.parent != home else "default"
        if args.diff:
            if name != args.diff:
                continue
            print(f"--- {soul}\n+++ {soul} (after)")
            print("+" + blk.replace("\n", "\n+").rstrip("+"))
            return 0
        drift.append(name)
        if not args.check:
            soul.write_text(new, encoding="utf-8")
            applied += 1

    if args.check:
        print("soul-sync: drift in %d/%d files: %s" % (len(drift), len(targets(home)), ", ".join(drift) or "none"))
    else:
        print(f"soul-sync: base prompt synced into {applied}/{len(targets(home))} files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
