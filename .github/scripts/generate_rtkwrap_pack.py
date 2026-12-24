"""Generate the dcg pack that stops rtk from hiding a command Codex forbids.

Source of truth: the plain `forbidden` rules in the Codex rule file.
Usage, from the repository root:
  python3 .github/scripts/generate_rtkwrap_pack.py dot_codex/rules/default.rules > dot_config/dcg/packs/rtkwrap.yaml
Add --check FILE to compare instead: exit 1 when the pack is out of date.
"""
import itertools
import re
import sys
from collections import defaultdict
from pathlib import Path

# `rtk lint X` also starts X, but nobody types that for a forbidden command, and its
# arguments are file patterns that look like one.
LAUNCHERS = ["proxy", "bypass", "run", "err", "test", "summary", "env"]
# dcg guards every harness, and Claude and Cursor may run this one. The simple wrapped forms
# (`rtk X`, `rtk proxy X`) stay allowed there and get a Codex rule. All other forms are blocked.
ALLOWED_ELSEWHERE = {("gh", "pr", "merge")}


def forbidden(path):
    found = []

    class Names(defaultdict):
        def __missing__(self, key):
            return lambda *args, **kwargs: None

    def prefix_rule(pattern, decision="allow", **_):
        if decision == "forbidden" and pattern[0] != "rtk":
            for words in itertools.product(*[p if isinstance(p, list) else [p] for p in pattern]):
                found.append(words)

    exec(Path(path).read_text(), Names(None, prefix_rule=prefix_rule))
    return sorted(set(found) - ALLOWED_ELSEWHERE)


def alternatives(rules):
    return "|".join(r"\s+".join(re.escape(word).replace(r"\-", "-") for word in rule) for rule in rules)


# Building blocks, in fancy-regex syntax.
RTK = r"(?:[^\s\"';&|()]*/)?rtk\s+"
PATH = r"(?:/(?:[^\s\"';&|()]*/)?)?"
VALUE = r"(?:\"[^\"]*\"|'[^']*'|[^\s;&|\"'])*"
END = r"(?=[\s\"';&|)]|$)"
# What may stand in front of a command without changing which command runs.
# `command -v ssh` only looks ssh up, so it does not count.
PREFIX = (rf"\w+={VALUE}\s+|(?:if|elif|while|until|then|do|else|!)\s+"
          rf"|{PATH}(?:env|command(?!\s+(?:-p\s+)?-\w*[vV])|exec|time|nohup)\s+"
          rf"|{PATH}timeout\s+(?:-[ks]\s+\S+\s+|-\S+\s+)*[\d.]+[smhd]?\s+|{PATH}(?:ba|z|da)?sh\s+(?=-)")
# A flag that takes a separate value is listed with it. -c and --command introduce the command.
FLAG = (r"--shell(?:=|\s+)\S+\s+|-u\s+\S+\s+|-\w*o\s+pipefail\s+|(?:-c|--command)(?:=|\s*)"
        rf"|(?!-u\s|-c|--command|--shell)-[^\s;&|\"'=]*(?:={VALUE})?\s+")
# A launcher name counts only right after rtk. `rtk proxy test -x FILE` is the shell's own test.
NAMES = "|".join(name + (r"(?!\s+!?\s*-)" if name == "test" else "") for name in LAUNCHERS)
LAUNCH = rf"{RTK}(?:{FLAG})*(?:(?:{NAMES})\s+)?"
WRAPPER = rf"(?:(?:[\"']\s*)?(?:{PREFIX}|{FLAG}|{LAUNCH}))*(?:[\"']\s*)?"
# A lone | & ( or { counts only next to a space: "a|ssh" is a search, "a | ssh" is a pipe.
SPLIT = r"(?:&&|\|\||[;`\n]|\$\(|\s[|&({]|[|&({](?=\s))"
START = rf"(?:^\s*[({{]?|{SPLIT})\s*(?:{PREFIX}|(?<=sh )-\w+\s+[\"']?)*"
# A quoted command string, up to a point where the next command begins.
STRING = rf"(?:\"(?:\\.|[^\"\\])*?|'[^']*?){SPLIT}\s*"


def patterns(rules):
    """The forbidden command itself, one later in a command string, and a disguised merge."""
    single = alternatives(rule for rule in rules if len(rule) == 1)
    several = alternatives(rule for rule in rules if len(rule) > 1)
    shared = alternatives(sorted(ALLOWED_ELSEWHERE))
    simple = rf"{RTK}(?:(?:{'|'.join(LAUNCHERS)})\s+)?(?:{shared})"
    return (
        rf"{START}{LAUNCH}{WRAPPER}{PATH}(?:{alternatives(rules)}){END}",
        # Inside a string, a one-word command needs arguments. Two words, like `npm publish`, do not.
        rf"{START}{LAUNCH}{WRAPPER}{STRING}{WRAPPER}{PATH}(?:(?:{single})(?=\s)|(?:{several}){END})",
        rf"{START}(?!{simple}){LAUNCH}{WRAPPER}(?:{STRING}{WRAPPER})?{PATH}(?:{shared}){END}",
    )


def text_only():
    """One simple command whose quoted arguments are only text, such as a commit message."""
    word = r"(?:\"(?:[^\"`$]|\$(?!\())*\"|'[^']*'|[^\s\"'`;&|()$<>]+)"
    program = r"(?:git\s+(?:commit|tag|log|grep|notes)|jj\s+(?:commit|describe|desc)|rg|grep|echo|printf)"
    return rf"^\s*{RTK}(?:(?:{'|'.join(LAUNCHERS)})\s+)?{program}(?:[ \t]+{word})*\s*$"


HEADER = """\
# Generated from the forbidden rules in ~/.codex/rules/default.rules. Do not edit
# by hand: change the Codex rule, then run .github/scripts/generate_rtkwrap_pack.py.
# Codex matches a rule against the first words of a command, so `ssh host` is
# forbidden while `rtk ssh host` and `rtk bypass "ssh host"` match nothing.
# This stops careless use, not a determined one. It does not see a command behind
# xargs, a variable, a script file, `rtk lint`, a pipe without spaces inside a
# command string, or a flag that takes a value it does not know. Validate: dcg pack validate ~/.config/dcg/packs/rtkwrap.yaml
schema_version: 1
id: user.rtkwrap
name: Wrapped Command Guard
version: 1.0.0

description: |
  Blocks a command that the Codex rules forbid when it is wrapped in rtk.
  It covers plain rtk, its launchers, flags, nested rtk, a full path, common
  wrappers such as env and timeout, and a quoted command string.

keywords:
  - rtk

destructive_patterns:
"""
ENTRY = """\
  - name: {name}
    pattern: '{pattern}'
    severity: high
    description: {description}
    explanation: |
      The Codex rules forbid this command. Putting rtk in front of it does not
      change that. Do not look for another way to run it. Tell the owner what
      you need and give them the plain command.
"""
MERGE = """\
  - name: rtk-wrapped-merge
    pattern: '{pattern}'
    severity: high
    description: Run gh pr merge without extra rtk flags or quotes, so that this harness's own rule decides.
    explanation: |
      Some harnesses may merge and Codex may not. Flags, quotes, and nested rtk
      hide the merge from that rule. Use the plain command. If it is refused,
      leave the merge to the owner.
"""
SAFE = """\
safe_patterns:
  - name: rtk-text-argument
    pattern: '{pattern}'
    description: A search or a commit message may mention a wrapped command.
"""


def render(rules):
    def quote(text):
        return text.replace("'", "''")

    direct, chained, merge = patterns(rules)
    return HEADER + "\n".join([
        ENTRY.format(name="rtk-wrapped-forbidden", pattern=quote(direct),
                     description="rtk wraps a command that the owner forbids for agents."),
        ENTRY.format(name="rtk-wrapped-forbidden-in-string", pattern=quote(chained),
                     description="A command string passed to rtk contains a command that the owner forbids for agents."),
        MERGE.format(pattern=quote(merge)),
        SAFE.format(pattern=quote(text_only())),
    ])


if __name__ == "__main__":
    text = render(forbidden(sys.argv[1]))
    if "--check" in sys.argv:
        current = Path(sys.argv[-1]).read_text()
        print("up to date" if current == text else "OUT OF DATE: run the generator again")
        sys.exit(current != text)
    sys.stdout.write(text)
