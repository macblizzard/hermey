"""The state row's face sits on the line and is sized from it, not from a literal.

The owner's screenshot (2026-12-06) showed the in-progress line with the face's centre level with
the *top* of the phrase and its bottom floating above the baseline: a superscript, not a pair. A
face is not text, so `.firstTextBaseline` aligns a face by its **bottom edge** — which is what put
it there. Three things have to hold together, so each is pinned:

  * **alignment** — the row is centred, and the phrase is held to one line, so the container's centre
    is the first line's centre;
  * **size** — the face is derived from the phrase font's own line height (and the owner asked for
    20 % more than the first derivation: 1.2 × 1.2 = 1.44);
  * **gap** — one named constant, because both shells draw this row from this one view.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Sources" / "HermeyUI" / "WorkingStatus.swift").read_text(encoding="utf-8")


def code_only(source: str) -> str:
    """The file with its `//` and `///` comments removed.

    These guards are about what the view *does*. The file names `.firstTextBaseline` in prose
    precisely because it is gone, and scanning comments would make that documentation unwritable.
    """
    kept = []
    for line in source.splitlines():
        stripped = line.strip()
        if stripped.startswith("//"):
            continue
        kept.append(re.sub(r"\s//.*$", "", line))
    return "\n".join(kept)


CODE = code_only(SOURCE)


class TheStateRowIsOneLine(unittest.TestCase):
    def test_the_row_is_centred_not_baseline_aligned(self) -> None:
        self.assertIn("HStack(alignment: .center, spacing: Self.avatarGap)", CODE)
        self.assertNotIn(".firstTextBaseline", CODE,
                         "baseline alignment hangs a face off the words: it is the bug")

    def test_the_phrase_is_one_line_so_the_centre_is_the_lines_centre(self) -> None:
        self.assertIn(".lineLimit(1)", CODE)

    def test_the_face_is_sized_from_the_phrase_font_not_from_a_literal(self) -> None:
        self.assertRegex(CODE, r"lineHeight:\s*CGFloat\s*\{\s*TypeScale\.pointSize\(Tokens\.textMD\)\s*\*\s*1\.2\s*\}")
        self.assertRegex(CODE, r"avatarSide:\s*CGFloat\s*\{\s*lineHeight\s*\*\s*avatarToLineRatio\s*\}")
        self.assertNotRegex(CODE, r"avatarSide:\s*CGFloat\s*=\s*1[0-9](\.[0-9]+)?\b",
                            "a bare point size cannot follow the text step")

    def test_the_face_is_twenty_percent_bigger_than_the_first_derivation(self) -> None:
        found = re.search(r"avatarToLineRatio:\s*CGFloat\s*=\s*([0-9.]+)", CODE)
        self.assertIsNotNone(found)
        self.assertAlmostEqual(float(found.group(1)), 1.44, places=2)

    def test_the_gap_is_a_named_constant(self) -> None:
        self.assertRegex(CODE, r"avatarGap:\s*CGFloat\s*=\s*6\b")
        self.assertNotRegex(CODE, r"HStack\(alignment: \.center, spacing: 8\)")


if __name__ == "__main__":
    unittest.main()
