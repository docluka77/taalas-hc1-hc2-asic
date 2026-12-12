"""Run with python3 -B test_pressure.py /absolute/path/to/bins."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from analyze import tables, rank


class TestPressure(unittest.TestCase):
    def test_packed_columns(self):
        prefix = "Number of violations = 1198675.\nViol/Layer        Via1 Metal2\n"
        row = f"{'Short':15}{719:7}{1197956:7}\n"
        self.assertEqual(tables(prefix+row)[0]["Metal2"]["Short"], 1197956)
        with self.assertRaises(ValueError):
            tables(prefix+row.replace("719", "718"))

    def test_edges(self):
        hot = [0, 0, 1, 0, 120, 0, 20]
        adjacent = [100800, 0, 1, 0, 60, 0, 20]
        partial = [8971200, 0, 1, 0, 1200, 0, 150]
        macro = [302400, 0, 1, 1, 1200, 0, 150]
        self.assertEqual(rank([partial, hot, adjacent, macro]), rank([hot]))
        self.assertEqual(len(rank([hot])), 1)

    def test_segments(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            (work/"inst").write_text("a m 100790 0 100810 10 0\nb n 0 10 40 40 1\n")
            (work/"route").write_text(
                "A\n(\n100820 0 Metal3 100770 0 Metal3\n"
                "100820 0 Metal3 100820 0 Metal2\n"
                "100820 0 Metal2 100820 100810 Metal2\n)\n")
            lines = subprocess.check_output([binary, "inst", "route"], cwd=tmp, text=True).splitlines()
            self.assertEqual(lines[0], "1 1 1 100860")
            self.assertEqual(lines[1], "0 0 100 1200 0 30 0")
            self.assertIn("100800 0 100 0 100800 20 1", lines)
            self.assertIn("100800 100800 0 0 10 0 0", lines)


if __name__ == "__main__":
    binary = Path(sys.argv.pop()).resolve(strict=True)
    unittest.main()
