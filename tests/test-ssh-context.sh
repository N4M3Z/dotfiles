#!/bin/bash
# The ssh wrapper (dot_local/bin/executable_ssh) must say where a connection
# goes and which program asked, and must then start the real ssh with the same
# arguments. The askpass helper (dot_local/bin/executable_ssh-askpass) must
# show that line with the prompt. A stub ssh answers `-G` from a fixture and
# records every other call. A stub osascript records the dialog. No connection
# is made and no dialog opens.
# Source: https://github.com/N4M3Z/dotfiles

set -o pipefail

ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/ssh-context.XXXXXX")" || exit 1
trap 'command rm -rf "$tmp"' EXIT

failures=0
ok() { echo "ok $1"; }
fail() { echo "FAIL $1"; failures=$((failures + 1)); }
# is <name> <got> <want>
is() {
    if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1"; printf '    got:  %s\n    want: %s\n' "$2" "$3"; fi
}

real_ssh="$(command -v ssh || true)"
system_path="${PATH}"

mkdir -p "${tmp}/bin" "${tmp}/real" "${tmp}/git" "${tmp}/jj"
cp "${ROOT}/dot_local/bin/executable_ssh" "${tmp}/bin/ssh"
cp "${ROOT}/dot_local/bin/executable_ssh-askpass" "${tmp}/bin/ssh-askpass"
chmod +x "${tmp}/bin/ssh" "${tmp}/bin/ssh-askpass"

cat > "${tmp}/real/ssh" <<'STUB'
#!/bin/sh
if [ "$1" = "-G" ]; then
    [ -n "${STUB_NO_SETTINGS:-}" ] && exit 255
    printf 'host fixture-box\nuser fixture-user\nhostname box.example.test\nport 22\n'
    exit 0
fi
{
    printf 'context=%s\n' "${SSH_PROMPT_CONTEXT-unset}"
    for arg in "$@"; do printf 'arg=%s\n' "${arg}"; done
} > "${STUB_LOG}"
exit 7
STUB
cat > "${tmp}/real/osascript" <<'STUB'
#!/bin/sh
{ printf 'name=%s\nkind=%s\ntext=%s\n' "$1" "$3" "$2"; } > "${STUB_DIALOG}"
cat > "${STUB_SCRIPT}"
[ -n "${STUB_ANSWER:-}" ] && printf '%s\n' "${STUB_ANSWER}"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "${tmp}/real/ssh" "${tmp}/real/osascript"

export PATH="${tmp}/bin:${tmp}/real:/usr/bin:/bin"
export STUB_LOG="${tmp}/ssh.log" STUB_DIALOG="${tmp}/dialog.log" STUB_SCRIPT="${tmp}/dialog.applescript"
unset SSH_PROMPT_CONTEXT SSH_ASKPASS_PROMPT SSH_CONNECTION STUB_NO_SETTINGS STUB_ANSWER STUB_EXIT

# Two programs with known names, each a link to bash that runs a script named
# `push` from its own folder. ps then shows `./git push origin main` above ssh
# and `./jj push` above that, as a push through jj does. The shell at the top
# has no script and no -c, like a shell at a prompt, so the list ends there.
ln -s "$(command -v bash)" "${tmp}/git/git"
ln -s "$(command -v bash)" "${tmp}/jj/jj"
cat > "${tmp}/git/push" <<'SCRIPT'
ssh -p 2222 fixture-box 'echo one two'
exit $?
SCRIPT
cat > "${tmp}/jj/push" <<SCRIPT
bash -c 'cd "${tmp}/git" && ./git push origin main; exit \$?'
exit \$?
SCRIPT
logged() { sed -n "s/^$1=//p" "${STUB_LOG}"; }

# A command sandbox can hide other processes from ps. The wrapper then names
# the destination alone, and ssh still runs.
if ps -o ppid= -o args= -p "$$" > /dev/null 2>&1; then
    asked=" for: git push origin"
    above=" (jj push)"
else
    echo "note: ps reads no process here (a command sandbox), so no line names a program"
    asked=""
    above=""
fi

(cd "${tmp}/jj" && bash <<< './jj push' > "${tmp}/out" 2> "${tmp}/err")
is "the real ssh's exit status comes back" "$?" 7
is "the line names the destination and the programs that asked" \
    "$(logged context)" "ssh to fixture-user@fixture-box${asked}${above}"
is "the real ssh gets the same arguments" "$(logged arg | tr '\n' '|')" "-p|2222|fixture-box|echo one two|"
is "nothing goes to a stderr that is not a terminal" "$(cat "${tmp}/err")" ""

(cd "${tmp}/git" && bash <<< 'ssh fixture-box' > /dev/null 2>&1)
is "a command at the prompt names the destination alone" "$(logged context)" "ssh to fixture-user@fixture-box"

# git as jj starts it: options and their values come before the subcommand.
if command -v perl > /dev/null 2>&1; then
    printf 'system("ssh", "fixture-box");\nexit($? >> 8);\n' > "${tmp}/as-git.pl"
    (cd "${tmp}/git" && bash <<< "(exec -a git perl '${tmp}/as-git.pl' -c core.fsmonitor=false --git-dir /fixture/.git push --porcelain --no-verify -- origin refs/heads/main)" > /dev/null 2>&1)
    is "options and their values stay out of the line" "$(logged context)" "ssh to fixture-user@fixture-box${asked}"
else
    echo "skip the options case: perl is not installed"
fi

# On a terminal the line is on screen. The command runs in a new terminal, and
# what that terminal shows comes back. A wait of ten seconds with no output
# ends the read, so a stuck command cannot stop the test.
cat > "${tmp}/in-terminal.py" <<'PYTHON'
import os, pty, select, sys

pid, terminal = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
shown = b""
while select.select([terminal], [], [], 10)[0]:
    try:
        data = os.read(terminal, 4096)
    except OSError:
        break
    if not data:
        break
    shown += data
os.waitpid(pid, 0)
sys.stdout.buffer.write(shown)
PYTHON
if (cd "${tmp}/git" && python3 "${tmp}/in-terminal.py" true) > /dev/null 2>&1; then
    (cd "${tmp}/git" && python3 "${tmp}/in-terminal.py" bash -c './git push origin main; exit $?' \
        > "${tmp}/screen" 2> /dev/null < /dev/null)
    # Here the programs above git are this test's own, so the start is compared.
    screen="$(tr -d '\r' < "${tmp}/screen")"
    want="ssh to fixture-user@fixture-box${asked}"
    is "the line goes to a stderr that is a terminal" "${screen:0:${#want}}" "${want}"
else
    echo "skip the terminal case: this run cannot open a terminal"
fi

# No destination to read (ssh -V, a wrong option): ssh still runs, with no line.
(cd "${tmp}/git" && SSH_PROMPT_CONTEXT=stale STUB_NO_SETTINGS=1 bash <<< 'ssh -V' > /dev/null 2>&1)
is "ssh runs when the destination cannot be read" "$(logged arg)" "-V"
is "a line from an outer ssh does not pass on" "$(logged context)" "unset"

# The same line through the real ssh, when one is installed. A Match exec line
# in a fixture config writes down what the real ssh received.
if [[ -n "${real_ssh}" ]]; then
    cat > "${tmp}/config" <<CONFIG
Host fixture-alias
    HostName box.example.test
    User fixture-user
Match exec "printenv SSH_PROMPT_CONTEXT > '${tmp}/real-context'"
CONFIG
    (cd "${tmp}/git" && PATH="${tmp}/bin:${system_path}" bash <<< "ssh -F '${tmp}/config' -G fixture-alias" > /dev/null 2>&1)
    case "$(cat "${tmp}/real-context" 2> /dev/null)" in
        "ssh to fixture-user@fixture-alias"|"ssh to fixture-user@box.example.test")
            ok "the real ssh -G gives the destination: $(cat "${tmp}/real-context")" ;;
        *) fail "the real ssh -G gives the destination"; sed 's/^/    /' "${tmp}/real-context" 2> /dev/null ;;
    esac
else
    echo "skip the real ssh case: no ssh is installed"
fi

# The askpass helper.
context="ssh to fixture-user@fixture-box for: git push origin (jj push)"
pin_prompt="Enter PIN for ED25519-SK key /fixture/key: "
touch_prompt="Confirm user presence for key ED25519-SK SHA256:fixture"
dialog() { sed -n "s/^$1=//p" "${STUB_DIALOG}"; }
dialog_text() { sed -n '/^text=/,$p' "${STUB_DIALOG}" | sed '1s/^text=//'; }

answer="$(SSH_PROMPT_CONTEXT="${context}" STUB_ANSWER=123456 ssh-askpass "${pin_prompt}")"
is "the answer of the dialog goes to ssh" "${answer}" "123456"
is "the dialog shows the line, then the prompt" "$(dialog_text)" "${context}"$'\n\n'"${pin_prompt}"
is "the script comes on stdin, so the text is an argument" "$(dialog name)" "-"
is "a PIN prompt hides the answer" "$(dialog kind)" ""

SSH_PROMPT_CONTEXT="${context}" SSH_ASKPASS_PROMPT=none ssh-askpass "${touch_prompt}" > /dev/null
is "a touch notice has no answer field" "$(dialog kind)" "none"
is "a touch notice shows the line" "$(dialog_text)" "${context}"$'\n\n'"${touch_prompt}"

SSH_ASKPASS_PROMPT=confirm STUB_EXIT=1 ssh-askpass "Allow use of key?" > /dev/null
is "a cancelled question exits non-zero" "$?" 1
is "a question is a yes or no dialog" "$(dialog kind)" "confirm"
is "a prompt without the line shows the prompt alone" "$(dialog_text)" "Allow use of key?"

STUB_ANSWER=yes ssh-askpass "Are you sure you want to continue connecting (yes/no/[fingerprint])? " > /dev/null
is "the host key question shows the answer" "$(dialog kind)" "visible"

# The dialog script must compile. A command sandbox hides the dialog commands
# from AppleScript, and then no script that uses them compiles: a one-line
# script shows whether this run can tell.
echo 'display dialog "probe"' > "${tmp}/probe.applescript"
if [[ ! -x /usr/bin/osacompile ]]; then
    echo "skip the compile case: osacompile is macOS only"
elif ! /usr/bin/osacompile -o "${tmp}/probe.scpt" "${tmp}/probe.applescript" 2> /dev/null; then
    echo "skip the compile case: AppleScript has no dialog commands here (a command sandbox)"
else
    if /usr/bin/osacompile -o "${tmp}/dialog.scpt" "${STUB_SCRIPT}" 2> "${tmp}/compile.err"; then
        ok "the dialog script compiles"
    else
        fail "the dialog script compiles"
        sed 's/^/    /' "${tmp}/compile.err"
    fi
fi

# A remote session with no terminal has nowhere to ask.
if { : > /dev/tty; } 2> /dev/null; then
    echo "skip the no-terminal case: this run has a terminal"
else
    : > "${STUB_DIALOG}"
    SSH_CONNECTION="192.0.2.1 1 192.0.2.2 22" SSH_PROMPT_CONTEXT="${context}" \
        ssh-askpass "${pin_prompt}" > /dev/null 2> "${tmp}/err"
    is "a remote session with no terminal exits non-zero" "$?" 1
    is "a remote session opens no dialog" "$(cat "${STUB_DIALOG}")" ""
    if grep -qF "${context}" "${tmp}/err"; then ok "the error names the line"; else fail "the error names the line"; fi
fi

if [[ ${failures} -gt 0 ]]; then
    echo "test-ssh-context: ${failures} failure(s)"
    exit 1
fi
echo "test-ssh-context: the wrapper and the askpass helper say what each prompt is for"
