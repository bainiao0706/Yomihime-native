"""Run with the same Python environment as the MCP server."""
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "assets"))
import translation_mcp as bridge


class CliTests(unittest.TestCase):
    def test_dispatch(self):
        for name, flag in [("codex", "-i"), ("chatgpt", "-i"),
                           ("gemini", "-o")]:
            with self.subTest(name=name), TemporaryDirectory() as cwd, \
                    patch.object(bridge.shutil, "which", return_value=name), \
                    patch.object(bridge.subprocess, "run") as run:
                Path(cwd, "page.png").touch()
                run.return_value.returncode = 0
                run.return_value.stdout = '{"regions":[]}'
                result = bridge.translate_page(name, cwd, "ja", "zh", {}, key="SECRET")
                self.assertEqual(json.loads(result), {"regions": []})
                args, kwargs = run.call_args
                self.assertEqual(kwargs["cwd"], cwd)
                self.assertIn(flag, args[0])
                self.assertNotIn("SECRET", str(run.call_args))
                self.assertIn("page.png", str(run.call_args))
                run.return_value.stdout = "invalid"
                with self.assertRaises(ValueError):
                    bridge.translate_page(name, cwd, "auto", "zh", {})

    def test_dialogue_context_without_image(self):
        layout = [[0, 80, 15, 98, 24], [0, 12, 15, 35, 22]]
        with patch.object(bridge.shutil, "which", return_value="codex"), patch.object(bridge.subprocess, "run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = '{"lines":[]}'
            bridge.translate_texts("codex", ["Why?", "Rain."], "en", "zh", {}, layout=layout)
            args, kwargs = run.call_args
            self.assertNotIn("-i", args[0])
            self.assertNotIn("page.png", kwargs["input"])
            self.assertEqual(json.loads(kwargs["input"].split("Metadata: ")[1])["layout"], layout)

    def test_missing_binary(self):
        with patch.object(bridge.shutil, "which", return_value=None), patch.object(bridge.os.path, "isfile", return_value=False):
            with self.assertRaisesRegex(ValueError, "codex"):
                bridge.check_provider("codex")


if __name__ == "__main__":
    unittest.main()
