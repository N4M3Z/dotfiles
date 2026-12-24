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
            "status", "st", "log -r @", "diff", "diff --stat", "diff --git", "show", "root",
            "bookmark list", "bookmark l", "b list", "b l", "workspace list", "workspace root",
            "config get ui.color", "file list", "git remote list", "git root",
            "config g ui.color", "config l", "config p --user", "tag l",
            "op log", "operation show", "sparse list", "tag list", "log -G -p",
            "util backend name", "util config-schema",
            "--ignore-working-copy log -r @", "--no-pager --quiet diff",
            "diff -- --tool", "file show -- --config",
        ])

    def test_inspection_overrides_require_review(self):
        self.check_commands("prompt", [
            'diff --config ui.diff-formatter=["/example/formatter"]',
            "diff --config-file settings.toml", "diff --tool /example/formatter",
            "--no-pager --quiet diff --tool /example/formatter",
            "diff --stat --config-file settings.toml", "show --git --config ui.color=never",
            "log -G -p --tool formatter", "op show -p --tool formatter",
            "operation diff --tool formatter", "op log --tool formatter",
            "evolog --tool formatter", "interdiff --tool formatter", "util diff --tool formatter a b",
            "status --config-file settings.toml", "--ignore-working-copy st --config ui.color=never",
            "b l --config-file settings.toml", "git remote list --config-file settings.toml",
            "util backend name --config-file settings.toml", "util config-schema --config ui.color=never",
            "workspace root --config ui.color=never",
        ])

    def test_mutating_shorthand_requires_review(self):
        self.check_commands("prompt", [
            f"{group} {action}"
            for group in ("bookmark", "b")
            for action in ("a main", "c topic", "d main", "f topic", "m topic", "r old new", "s topic", "t topic@origin")
        ] + [
            "--no-pager b d main", "config e --user", "config s --repo ui.color never",
            "config u --repo ui.color", "tag d v1", "tag s v1",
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
