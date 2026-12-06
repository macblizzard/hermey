"""The two products stay in their own trees.

Hermey and Dunebot are separate repositories, separate bundles and separate sideload sources. What
they must *not* share is a working tree: a rename made for one product landed in the other, and this
suite went quietly red for weeks because the Swift test target would not even compile —
`CardTheme.hermey` in the tests, `CardTheme.dunebot` in the sources. Nothing caught it, because a
test that cannot compile looks exactly like a test nobody runs.

So the rule is mechanical and blunt: **this tree names this product and nothing else.** A shared
module may not wear a product's name at all — that is what `CardTheme.house` is — and no file under
`Sources/`, `Apps/`, `Tools/` or the project manifest may mention the other product. If a change
needs the other name here, it belongs in the other repository.

The exception is history: commit messages and the changelog record what happened, and rewriting them
to satisfy a lint would be a lie.
"""
from __future__ import annotations

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

#: Where the other product's name may not appear at all.
GUARDED = ("Sources", "Apps", "Tools")

#: Suffixes worth reading. Everything else (images, archives, build products) is skipped, and the
#: check never walks `.git` or a derived-data directory.
SUFFIXES = {".swift", ".py", ".sh", ".md", ".yml", ".yaml", ".json", ".plist", ".strings",
            ".html", ".css", ".js", ".ts", ".xml", ".entitlements", ".pbxproj", ".txt"}

SKIP_DIRS = {".git", ".build", "build", "DerivedData", "dist", "node_modules", "dd"}


def _files() -> list[pathlib.Path]:
    found: list[pathlib.Path] = []
    for area in GUARDED:
        base = ROOT / area
        if not base.is_dir():
            continue
        for path in base.rglob("*"):
            if any(part in SKIP_DIRS for part in path.parts):
                continue
            if path.is_file() and path.suffix in SUFFIXES:
                found.append(path)
    manifest = ROOT / "project.yml"
    if manifest.is_file():
        found.append(manifest)
    return found


class ThisTreeNamesThisProductOnly(unittest.TestCase):
    def test_no_file_mentions_the_other_product(self) -> None:
        offenders: list[str] = []
        for path in _files():
            try:
                text = path.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for number, line in enumerate(text.splitlines(), start=1):
                if "dunebot" in line.lower():
                    offenders.append(f"{path.relative_to(ROOT)}:{number}: {line.strip()[:90]}")
        self.assertEqual(
            offenders, [],
            "the other product's name appears in this tree — it belongs in its own repository:\n"
            + "\n".join(offenders),
        )

    def test_the_shared_card_theme_is_named_for_neither_product(self) -> None:
        # A shared module is consumed by both apps, so a theme called after one of them is how the
        # previous rename got here. `house` is the name that means "this app's own palette".
        theme = (ROOT / "Sources/HermesCards/CardTheme.swift").read_text()
        self.assertIn("public static let house = CardTheme()", theme)
        for product in ("hermey", "dunebot"):
            self.assertNotIn(f"public static let {product} = CardTheme()", theme.lower())
