"""Test the rtkwrap pack through dcg. dcg only judges text: no command below is ever run.

The three force-push rules are generated like the rest but have no case here,
because dcg's own git rules and the gitpush pack already cover them.
Run from anywhere: python3 tests/test_rtkwrap_pack.py
"""
import json
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / ".github/scripts"))
from generate_rtkwrap_pack import forbidden, render  # noqa: E402

PACK = ROOT / "dot_config/dcg/packs/rtkwrap.yaml"
FORMS = [
    "rtk {}", "rtk proxy {}", "rtk bypass {}", "rtk run {}", "rtk err {}", "rtk test {}", "rtk summary {}",
    "rtk -v {}", "rtk -vvvv {}", "rtk --skip-env {}", "rtk -v proxy {}", "rtk bypass -v {}",
    "rtk -- {}", "rtk bypass -- {}", "rtk run --skip-env {}", "rtk bypass rtk {}", "rtk rtk {}",
    'rtk bypass "{}"', "rtk run '{}'", 'rtk run -c "{}"', 'rtk run -c"{}"', 'rtk run --command="{}"',
    'rtk summary --shell sh "{}"', "/opt/homebrew/bin/rtk bypass {}", "rtk bypass env A=1 {}",
    "cd /x && rtk {}", "A=1 rtk bypass {}", 'rtk run "cd /x && {}"', "git status; rtk proxy {}",
    "rtk bypass /usr/bin/{}", "rtk env {}", "rtk env A=1 {}", "rtk command {}", "rtk time {}",
]
HARMLESS = [
    "rtk git status", "rtk -v git status", "rtk bypass git status", "rtk --skip-env cargo test", 'rtk run -c "echo ok"',
    "rtk bypass jj status", "rtk jj log", "rtk proxy gh pr edit 5 --body-file -", "rtk gh pr view 5", "rtk gh pr merge 5",
    "rtk gh auth status", "rtk gh release view v1", "rtk git push origin main", "rtk cargo build", "rtk npm run build",
    "rtk docker ps", "rtk read ssh_config.md", "rtk ls security", "rtk lint src/ssh", "rtk env", "rtk env | rg ssh", "rtk rg ssh docs", "rtk rg -n sudo README.md",
    "rtk test security-tests", "rtk err make dd-image", "rtk bypass cat launchctl.md", "rtk summary cargo publish-dry",
    "rtk rm build/output.txt", "rtk git log --grep ssh", "rtk diskutil list", "echo ssh",
    "git commit -m 'explain rtk ssh rule'", "rg 'rtk ssh' docs", "rtk bypass rg 'ssh host' docs",
    'rtk run "echo done; echo ssh is off"',
]
# Single cases that got past, or were wrongly blocked by, an earlier version of the pack.
# With ssh or scp allowed, main() skips the cases that name them.
MORE_BLOCKED = [
    "rtk bypass \"rtk ssh host\"",
    "rtk run -c \"rtk ssh host\"",
    "rtk run -c \"cd '/tmp' && ssh host\"",
    "rtk run -c \"if true; then ssh host; fi\"",
    "rtk run -c \"cd /app\nssh host\"",
    "rtk env -u FOO ssh host",
    "FOO=\"a b\" rtk ssh host",
    "rtk command -p ssh host",
    "rtk bypass \"sudo ls\"",
    "rtk bypass 'cd \"/a b\"; ssh host'",
    "rtk proxy sh -c \"ssh host\"",
    "rtk bypass bash -lc \"cd /x && ssh host\"",
    "rtk proxy timeout 20 ssh host",
    "rtk bypass timeout 5s /usr/bin/ssh host",
    "rtk run -c 'cd \"$repo\" && npm publish'",
    "rtk bypass \"gh pr merge 45\"",
    "rtk -v gh pr merge 45",
    "if rtk ssh -V; then echo yes; fi",
    "while rtk ssh host true; do sleep 1; done",
    "rtk run \"a |ssh host\"",
    "rtk bypass -- gh pr merge 45",
    "bash -lc 'rtk ssh host'",
    "rtk run -c 'npm login'",
    "(rtk ssh host)",
    "x=$(rtk ssh host)",
    "{ rtk ssh host; }",
    "rtk run -c \"cd repo && gh pr merge 123\"",
    "rtk proxy bash -euo pipefail -c \"ssh host\"",
    "bash -l -c \"rtk ssh host\"",
    "env -u FOO rtk ssh host",
    "rtk bypass timeout -k 5 10s ssh host",
    "rtk bypass bash -o pipefail -c \"cd /x; ssh host\"",
    "time -p rtk ssh host",
    "bash -c \" rtk ssh host\"",
    "rtk run -c 'gh pr checks 45 && gh pr merge 45 --squash'",
    "rtk run -c 'PATH=\"$HOME/.cargo/bin\":$PATH cargo publish'",
    "rtk proxy /opt/homebrew/bin/gh pr merge 45",
    "A=\"x\"y rtk ssh host",
    "rtk git commit -m \"x\"\nrtk ssh host",
    "rtk rg foo\nrtk sudo ls",
    "rtk rg foo && rtk ssh host",
    "rtk echo x | rtk ssh host",
    "rtk git commit -m \"$(rtk ssh host)\"",
    "rtk echo `rtk ssh host`",
    "rtk echo x; rtk bypass 'cd /; ssh host'",
    "rtk rg foo & rtk ssh host",
    "rtk git log\n\n  rtk proxy launchctl list",
]
HARMLESS += [
    "rtk test -k \"ssh|auth\"",
    "rtk test -k ssh",
    "rtk run -c \"if test -d /etc/ssh; then echo ok; fi\"",
    "rtk proxy test -x /usr/bin/ssh",
    "rtk run -c 'test -x /usr/bin/ssh && echo installed'",
    "rtk proxy command -pv ssh",
    "rtk proxy command -p -v ssh",
    "rtk rg \"foo; rtk ssh host\" README.md",
    "rtk git commit -m \"docs; rtk ssh blocked\"",
    "rtk pytest -k ssh",
    "rtk err pytest -k ssh",
    "rtk test npm run test -- ssh",
    "rtk bypass ls /etc/ssh",
    "rtk proxy ls -la /etc/ssh",
    "rtk git commit -m \"Refuse wrapped commands\n\nrtk ssh host is refused\"",
    "rg \"rtk ssh|rtk sudo\" docs/",
    "git commit -m \"block (rtk ssh)\"",
    "git commit -m \"Explain wrappers\n\nrtk ssh host is refused\"",
    "rtk bypass 'rg ssh|sudo README.md'",
    "rtk rg 'rtk git|rtk ssh' README.md",
    "gh pr merge 45",
    "rtk gh pr merge 45",
    "rtk proxy gh pr merge 45",
    "rtk bypass gh pr merge 45 --squash",
    "rtk proxy command -v ssh",
    "rtk bypass which ssh",
    "rtk proxy sh -c \"command -v ssh && echo yes\"",
    "cat > notes.md <<'EOF'\nrtk ssh host\nEOF",
    "rtk env -u ssh ls",
    "rtk test -k \"auth|ssh\"",
    "rtk lint \"app/(ssh)/page.tsx\"",
    "rtk rg \"ssh|sudo\" docs",
    "rtk git commit -m \"docs; ssh host is refused\"",
    "rtk bypass rg \"(ssh|sudo)\" docs",
    "rtk git log --grep \"fix; ssh\"",
    "echo \"rtk ssh host\"",
    "rtk gh pr view 5 --json title --jq \".title | ssh\"",
]
# Every rtk 1.4.0 subcommand, reviewed for whether it can start any program.
# A new name here means: check it, and add it to LAUNCHERS in the generator if it can.
REVIEWED = set("""ls tree read smart git gh glab aws psql pnpm err test json deps env find diff log dotnet docker
kubectl oc summary grep rg ast-grep init wget wc gain pipeline methods plugins tasks cc-economics config jest vitest
ctest prisma tsc ng next nix lint prettier format playwright cargo npm npx bun bunx curl discover session telemetry
llm-proxy learn run bypass recall pipe trust untrust verify ruff sqlfluff pytest mypy php phpunit phpstan pest paratest
ecs pint phpt rake rubocop rspec pip uv deno go sbt gt golangci-lint gradlew mvn mvnd hook-audit rewrite hook help""".split())
REVIEWED_VERSION = "1.4.0"


def new_subcommands():
    if not shutil.which("rtk"):
        return set()
    text = subprocess.run(["rtk", "--help"], text=True, capture_output=True).stdout
    listed = text.split("Commands:")[1].split("Options:")[0]
    return {line.split()[0] for line in listed.splitlines() if line.startswith("  ") and line[2] != " "} - REVIEWED


def judge(job):
    config, command = job
    done = subprocess.run(["dcg", "test", "--dialect", "posix", "--stdin", "--format", "json", "--config", config],
                          input=command, text=True, capture_output=True)
    data = json.loads(done.stdout)
    return data.get("decision"), data.get("rule_id")


def main():
    rules = forbidden(ROOT / "dot_codex/rules/default.rules")
    problems = []
    if PACK.read_text() != render(rules):
        problems.append("the pack is out of date: run .github/scripts/generate_rtkwrap_pack.py")
    problems += [f"new rtk subcommand to review: {name}" for name in sorted(new_subcommands())]
    cases = [form.format(" ".join(rule) + " x") for rule in rules if rule[:2] != ("git", "push") for form in FORMS]
    off = [name for name in ("ssh", "scp") if (name,) not in rules]
    cases += [c for c in MORE_BLOCKED if not any(name in c for name in off)]
    with tempfile.TemporaryDirectory() as folder, ThreadPoolExecutor(8) as pool:
        shutil.copyfile(PACK, Path(folder) / "rtkwrap.yaml")
        config = Path(folder) / "config.toml"
        config.write_text(f'[general]\ncheck_updates = false\n[packs]\ncustom_paths = ["{folder}/*.yaml"]\n')
        others = 0
        for command, (decision, rule) in zip(cases, pool.map(judge, [(str(config), c) for c in cases])):
            if decision != "deny":
                problems.append(f"not blocked: {command}")
            elif not str(rule).startswith("user.rtkwrap"):
                others += 1
        for command, (decision, rule) in zip(HARMLESS, pool.map(judge, [(str(config), c) for c in HARMLESS])):
            if decision == "deny":
                problems.append(f"wrongly blocked by {rule}: {command}")
    print(f"{len(cases)} wrapped forbidden commands and {len(HARMLESS)} harmless commands, {len(problems)} problems")
    print(f"{others} of them were stopped by one of dcg's own rules first")
    print("\n".join(problems[:30]))
    version = subprocess.run(["rtk", "--version"], text=True, capture_output=True).stdout if shutil.which("rtk") else ""
    if version and REVIEWED_VERSION not in version:
        print(f"NOTE: {version.strip()} is not the reviewed {REVIEWED_VERSION}. "
              "Check its release notes for new or hidden subcommands that run a program.")
    return bool(problems)


if __name__ == "__main__":
    sys.exit(main())
