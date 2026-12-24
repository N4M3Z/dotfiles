import json
import subprocess
import unittest
from pathlib import Path


RULES = Path(__file__).resolve().parents[1] / "dot_codex/rules/default.rules"


class JujutsuRules(unittest.TestCase):
    def check_commands(self, expected, commands):
        for prefix in (["jj"], ["rtk", "jj"]):
            for arguments in commands:
                command = prefix + arguments.split()
                with self.subTest(command=command):
                    output = subprocess.check_output(
                        ["codex", "execpolicy", "check", "--rules", str(RULES), "--", *command],
                        text=True,
                    )
                    self.assertEqual(json.loads(output).get("decision"), expected)

    def test_inspection_uses_session_defaults(self):
        self.check_commands(None, [
            "status", "st", "log -r @", "diff --stat", "show", "root",
            "bookmark list", "b list", "workspace list", "workspace root",
            "config get ui.color", "file list", "git remote list", "git root",
            "op log", "operation show", "sparse list", "tag list",
            "--ignore-working-copy log -r @", "--no-pager --quiet diff",
        ])

    def test_changes_and_external_commands_still_require_review(self):
        self.check_commands("prompt", [
            "new", "commit", "ci", "describe", "desc", "rebase", "abandon",
            "restore", "squash", "split", "undo", "sign", "push", "tug",
            "bookmark move", "b set", "workspace add", "workspace forget",
            "config set", "file delete", "git fetch", "git push", "git remote add",
            "git colocation disable", "op restore", "operation revert", "sparse set",
            "tag delete", "run", "util exec", "--ignore-working-copy rebase",
            "--no-pager --quiet b move", "bookmark --quiet set", "-R repo push",
            "--config ui.color=never commit", "--ignore-immutable rebase",
        ])


if __name__ == "__main__":
    unittest.main()
