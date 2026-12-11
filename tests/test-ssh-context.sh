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

# The real ssh of this machine: the first ssh on PATH that is not a copy of
# the wrapper. Where the dotfiles are applied, the wrapper itself leads PATH,
# and a test that put it on PATH beside its own copy would make the two start
# each other.
real_ssh=""
IFS=: read -ra path_folders <<< "${PATH}"
for folder in "${path_folders[@]}"; do
    candidate="${folder:-.}/ssh"
    [[ -x "${candidate}" && ! -d "${candidate}" ]] || continue
    grep -q '^[[:space:]]*export SSH_PROMPT_CONTEXT=' "${candidate}" 2> /dev/null && continue
    real_ssh="${candidate}"
    break
done

mkdir -p "${tmp}/bin" "${tmp}/real" "${tmp}/git" "${tmp}/jj"
cp "${ROOT}/dot_local/bin/executable_ssh" "${tmp}/bin/ssh"
cp "${ROOT}/dot_local/bin/executable_ssh-askpass" "${tmp}/bin/ssh-askpass"
chmod +x "${tmp}/bin/ssh" "${tmp}/bin/ssh-askpass"

cat > "${tmp}/real/ssh" <<'STUB'
#!/bin/sh
if [ "$1" = "-G" ]; then
    echo asked >> "${STUB_LOG}.asked"
    [ -n "${STUB_NO_SETTINGS:-}" ] && exit 255
    printf 'host fixture-box\nuser fixture-user\nhostname box.example.test\nport 22\n'
    for arg in "$@"; do [ "${arg}" = "-q" ] && printf 'loglevel QUIET\n'; done
    exit 0
fi
{
    printf 'context=%s\n' "${SSH_PROMPT_CONTEXT-unset}"
    printf 'named=%s\nown=%s\n' "${SSH_PROMPT_CONTEXT_PID-unset}" "$$"
    printf 'starts=%s\n' "${SSH_PROMPT_DEPTH-unset}"
    for arg in "$@"; do printf 'arg=%s\n' "${arg}"; done
} > "${STUB_LOG}"
echo call >> "${STUB_LOG}.calls"
exit 7
STUB
# The stub prints STUB_REPLY, the word that the dialog script would print.
# With STUB_HOLD it writes its process number to that file and stays open, as
# a dialog does.
cat > "${tmp}/real/osascript" <<'STUB'
#!/bin/sh
{ printf 'name=%s\nkind=%s\ntext=%s\n' "$1" "$3" "$2"; } > "${STUB_DIALOG}"
cat > "${STUB_SCRIPT}"
if [ -n "${STUB_HOLD:-}" ]; then
    echo "$$" > "${STUB_HOLD}"
    exec sleep 30
fi
[ -n "${STUB_REPLY:-}" ] && printf '%s\n' "${STUB_REPLY}"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "${tmp}/real/ssh" "${tmp}/real/osascript"

export PATH="${tmp}/bin:${tmp}/real:/usr/bin:/bin"
export STUB_LOG="${tmp}/ssh.log" STUB_DIALOG="${tmp}/dialog.log" STUB_SCRIPT="${tmp}/dialog.applescript"
unset SSH_PROMPT_CONTEXT SSH_PROMPT_CONTEXT_PID SSH_PROMPT_WRAPPERS SSH_PROMPT_DEPTH SSH_ASKPASS_PROMPT SSH_CONNECTION
unset STUB_NO_SETTINGS STUB_REPLY STUB_EXIT STUB_HOLD TERMINAL_INPUT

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
is "the line names the process that becomes the real ssh" "$(logged named)" "$(logged own)"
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
# what that terminal shows comes back. TERMINAL_INPUT is typed there after the
# first output. A wait of ten seconds with no output ends the read, so a stuck
# command cannot stop the test.
cat > "${tmp}/in-terminal.py" <<'PYTHON'
import os, pty, select, sys

typed = os.environ.get("TERMINAL_INPUT", "").encode()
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
    if typed:
        os.write(terminal, typed)
        typed = b""
os.waitpid(pid, 0)
sys.stdout.buffer.write(shown)
PYTHON
has_terminal=0
(cd "${tmp}/git" && python3 "${tmp}/in-terminal.py" true) > /dev/null 2>&1 && has_terminal=1
if [[ ${has_terminal} -eq 1 ]]; then
    (cd "${tmp}/git" && python3 "${tmp}/in-terminal.py" bash -c './git push origin main; exit $?' \
        > "${tmp}/screen" 2> /dev/null < /dev/null)
    # Here the programs above git are this test's own, so the start is compared.
    screen="$(tr -d '\r' < "${tmp}/screen")"
    want="ssh to fixture-user@fixture-box${asked}"
    is "the line goes to a stderr that is a terminal" "${screen:0:${#want}}" "${want}"

    (cd "${tmp}/git" && python3 "${tmp}/in-terminal.py" bash -c 'ssh -q fixture-box; exit $?' \
        > "${tmp}/screen" 2> /dev/null < /dev/null)
    is "ssh -q gets no line on the terminal" "$(tr -d '\r' < "${tmp}/screen")" ""
    want="ssh to fixture-user@fixture-box"
    carried="$(logged context)"
    is "ssh -q still carries the line to the helper" "${carried:0:${#want}}" "${want}"
else
    echo "skip the terminal cases: this run cannot open a terminal"
fi

# No destination to read (ssh -V, a wrong option): ssh still runs, with no line.
(cd "${tmp}/git" && SSH_PROMPT_CONTEXT=stale SSH_PROMPT_CONTEXT_PID=1 STUB_NO_SETTINGS=1 bash <<< 'ssh -V' > /dev/null 2>&1)
is "ssh runs when the destination cannot be read" "$(logged arg)" "-V"
is "a line from an outer ssh does not pass on" "$(logged context) $(logged named)" "unset unset"

# Two copies of the wrapper on PATH, as where the dotfiles are applied and a
# test brings its own copy: each takes the other for the real ssh. They must
# reach the real ssh one time and stop, in both orders on PATH. The earlier
# case has a stand-in for a copy of an earlier version, which keeps no list
# of the copies that ran.
#
# Copies that start each other with no end hold more processes each round,
# until the account can start none. So each case runs through bounded, which
# ends the whole process group of the case after three seconds, and also
# when a signal ends this test.
bounded_job=""
# end_group: end every process of the case's group. Return 0 when the group
# is gone.
end_group() {
    [[ -n "${bounded_job}" ]] || return 0
    kill -KILL -- "-${bounded_job}" 2> /dev/null
    wait "${bounded_job}" 2> /dev/null
    sleep 0.1
    ! kill -0 -- "-${bounded_job}" 2> /dev/null
}
trap 'end_group; command rm -rf "$tmp"' EXIT
# A signal ends the test through the EXIT trap. The shell also takes it as
# an interrupt when it cannot start a process, so the line names both. It
# goes to the test's own stderr, which a case may have sent elsewhere.
exec 8>&2
trap 'echo "test-ssh-context: interrupted by a signal, or the shell could not start a process (the process limit of the account)" >&8; exit 130' INT TERM HUP
# bounded <seconds> <command...>: the command's status, 124 when the time ran
# out and its process group was ended, or 125 when the group could not be
# ended. The group is ended in every case, so no process of a case outlives
# it. Call it in this shell, not in a subshell: the traps read bounded_job.
bounded() {
    local limit="$1" ticks=0 status=""
    shift
    # With job control on, the command gets a process group of its own.
    set -m
    "$@" &
    bounded_job=$!
    set +m
    while kill -0 "${bounded_job}" 2> /dev/null; do
        if [[ ${ticks} -ge $((limit * 10)) ]]; then
            status=124
            break
        fi
        sleep 0.1
        ticks=$((ticks + 1))
    done
    if [[ -z "${status}" ]]; then
        wait "${bounded_job}"
        status=$?
    fi
    end_group || status=125
    bounded_job=""
    return "${status}"
}
# The bound itself: a case that starts a child and does not end is ended
# after its time, with its child, and not after the child's own time.
SECONDS=0
bounded 2 bash -c 'sleep 30 & echo "$!" > "$0"; wait' "${tmp}/child" > /dev/null 2>&1
is "a case that does not end is ended after its time" "$?" 124
# The child itself must be gone: a group that was never made would leave it.
if [[ ${SECONDS} -le 10 && "$(cat "${tmp}/child")" =~ ^[0-9]+$ ]] && ! kill -0 "$(cat "${tmp}/child")" 2> /dev/null; then
    ok "the child of that case is gone too, in a few seconds"
else
    fail "the child of that case is gone too, in a few seconds"
    kill "$(cat "${tmp}/child")" 2> /dev/null
fi
bounded 2 bash -c 'exit 5' > /dev/null 2>&1
is "a case that ends gives its own status" "$?" 5
mkdir -p "${tmp}/second" "${tmp}/earlier" "${tmp}/marked"
cp "${ROOT}/dot_local/bin/executable_ssh" "${tmp}/second/ssh"
cat > "${tmp}/earlier/ssh" <<'EARLIER'
#!/bin/bash
# Stands for a copy of an earlier version: it asks the next ssh on PATH for
# the settings, exports its line, and becomes that ssh. It keeps no list.
self="${BASH_SOURCE[0]}"
IFS=: read -ra folders <<< "${PATH}"
for folder in "${folders[@]}"; do
    candidate="${folder:-.}/ssh"
    [[ -x "${candidate}" && ! -d "${candidate}" ]] || continue
    [[ "${candidate}" -ef "${self}" ]] && continue
    "${candidate}" -G "$@" > /dev/null 2>&1 < /dev/null
    export SSH_PROMPT_CONTEXT="earlier" SSH_PROMPT_CONTEXT_PID=$$
    exec "${candidate}" "$@"
done
exit 127
EARLIER
cat > "${tmp}/marked/ssh" <<'MARKED'
#!/bin/bash
# Stands for another copy of the wrapper, and writes down each start.
echo start >> "${STUB_LOG}.copy"
export SSH_PROMPT_CONTEXT="copy" SSH_PROMPT_CONTEXT_PID=$$
exec "${0%/marked/ssh}/real/ssh" "$@"
MARKED
chmod +x "${tmp}/second/ssh" "${tmp}/earlier/ssh" "${tmp}/marked/ssh"
for other in second earlier; do
    for order in "${tmp}/bin:${tmp}/${other}" "${tmp}/${other}:${tmp}/bin"; do
        first="the wrapper"
        [[ "${order}" == "${tmp}/bin:"* ]] || first="that copy"
        label="beside the ${other} copy, ${first} first on PATH"
        : > "${STUB_LOG}"
        : > "${STUB_LOG}.calls"
        : > "${STUB_LOG}.asked"
        bounded 3 env PATH="${order}:${tmp}/real:/usr/bin:/bin" \
            bash -c 'cd "$0" && ssh -p 2222 fixture-box' "${tmp}/git" > /dev/null 2>&1
        is "${label}: the real ssh's exit status comes back" "$?" 7
        is "${label}: the real ssh runs one time" "$(grep -c call "${STUB_LOG}.calls")" 1
        # A wrapper that is asked for the settings by another wrapper passes
        # the question on. So two copies of this version ask the real ssh two
        # times, one time for each copy, and not three times.
        [[ "${other}" != second ]] \
            || is "${label}: the real ssh is asked for the settings two times" "$(grep -c asked "${STUB_LOG}.asked")" 2
        # Each copy that keeps the list starts one time on the way to the real
        # ssh: a copy that takes a listed copy again would start a third time.
        is "${label}: the wrapper starts two times on the way" "$(logged starts)" 2
        is "${label}: the real ssh gets the same arguments" "$(logged arg | tr '\n' '|')" "-p|2222|fixture-box|"
        want="ssh to fixture-user@fixture-box"
        carried="$(logged context)"
        is "${label}: the line names the destination" "${carried:0:${#want}}" "${want}"
    done
done
# The inner ssh of ProxyJump starts through the wrapper again, below the ssh
# that the wrapper became. It must take the real ssh, and no copy of the
# wrapper that sits before it on PATH: the stand-in writes down each start.
: > "${STUB_LOG}"
: > "${STUB_LOG}.calls"
: > "${STUB_LOG}.copy"
bounded 3 env SSH_PROMPT_WRAPPERS="${tmp}/bin/ssh" PATH="${tmp}/bin:${tmp}/marked:${tmp}/real:/usr/bin:/bin" \
    bash -c 'cd "$0" && ssh fixture-box' "${tmp}/git" > /dev/null 2>&1
is "a wrapper that runs below itself reaches the real ssh" "$?$(grep -c call "${STUB_LOG}.calls")" "71"
is "a wrapper that runs below itself starts no copy of the wrapper" "$(cat "${STUB_LOG}.copy")" ""

# Another ssh wrapper that is no copy of this file, and that starts the next
# ssh on PATH: the wrapper cannot know it, so the two start each other, and
# only the fuse ends that. The chain must end by itself, with the fuse's
# error, after some hundred starts at most: a wrapper that is asked for the
# settings passes the question on, so the starts do not double at each step.
mkdir -p "${tmp}/foreign"
cat > "${tmp}/foreign/ssh" <<'FOREIGN'
#!/bin/bash
# Stands for an ssh wrapper of another kind: it becomes the next ssh on PATH.
echo start >> "${STUB_LOG}.foreign"
self="${BASH_SOURCE[0]}"
IFS=: read -ra folders <<< "${PATH}"
for folder in "${folders[@]}"; do
    candidate="${folder:-.}/ssh"
    [[ -x "${candidate}" && ! -d "${candidate}" ]] || continue
    [[ "${candidate}" -ef "${self}" ]] && continue
    exec "${candidate}" "$@"
done
exit 127
FOREIGN
chmod +x "${tmp}/foreign/ssh"
: > "${STUB_LOG}.calls"
: > "${STUB_LOG}.foreign"
bounded 30 env PATH="${tmp}/bin:${tmp}/foreign:${tmp}/real:/usr/bin:/bin" \
    bash -c 'cd "$0" && ssh fixture-box' "${tmp}/git" > /dev/null 2> "${tmp}/err"
is "beside a wrapper of another kind the chain ends by the fuse, and the real ssh does not run" "$?$(grep -c call "${STUB_LOG}.calls")" "1270"
starts="$(grep -c start "${STUB_LOG}.foreign")"
if [[ ${starts} -ge 20 && ${starts} -le 300 ]]; then
    ok "that chain ends after some hundred starts at most (${starts})"
else
    fail "that chain ends after some hundred starts at most (${starts})"
fi
if grep -qF "started 20 times in one chain" "${tmp}/err"; then ok "that chain ends with the fuse's error"; else fail "that chain ends with the fuse's error"; fi

# The fuse: after twenty starts of the wrapper in one chain of processes the
# next start ends with an error, and the real ssh does not run. The
# twentieth start itself works.
: > "${STUB_LOG}.calls"
(cd "${tmp}/git" && SSH_PROMPT_DEPTH=20 bash <<< 'ssh fixture-box' > /dev/null 2> "${tmp}/err")
is "a wrapper start after twenty starts in one chain ends with an error" "$?$(grep -c call "${STUB_LOG}.calls")" "1270"
if grep -qF "start each other" "${tmp}/err"; then ok "that error names the cause"; else fail "that error names the cause"; fi
(cd "${tmp}/git" && SSH_PROMPT_DEPTH=19 bash <<< 'ssh fixture-box' > /dev/null 2>&1)
is "the twentieth start reaches the real ssh" "$?$(grep -c call "${STUB_LOG}.calls") $(logged starts)" "71 20"
# A count from outside is text of another program: a form that the shell
# would run, and a number with a leading zero, both count as none.
for count in 'x[$(touch marker)]' '08' '1 + 1'; do
    (cd "${tmp}/git" && SSH_PROMPT_DEPTH="${count}" bash <<< 'ssh fixture-box' > /dev/null 2> "${tmp}/err")
    is "the count ${count} is taken as none" "$? $(logged starts) $(cat "${tmp}/err")" "7 1 "
done
if [[ -e "${tmp}/git/marker" ]]; then fail "a count runs no code"; else ok "a count runs no code"; fi

# A later copy knows an earlier one by the line that exports the line for the
# helper. The wrapper must keep that line in that form.
is "the wrapper has its export line in the form that a copy is known by" \
    "$(grep -c '^[[:space:]]*export SSH_PROMPT_CONTEXT=' "${tmp}/bin/ssh")" 1

# The same line through the real ssh, when one is installed. A Match exec line
# in a fixture config writes down what the real ssh received.
if [[ -n "${real_ssh}" ]]; then
    cat > "${tmp}/config" <<CONFIG
Host fixture-alias
    HostName box.example.test
    User fixture-user
Match exec "printenv SSH_PROMPT_CONTEXT > '${tmp}/real-context'"
CONFIG
    (cd "${tmp}/git" && PATH="${tmp}/bin:$(dirname "${real_ssh}"):/usr/bin:/bin" bash <<< "ssh -F '${tmp}/config' -G fixture-alias" > /dev/null 2>&1)
    case "$(cat "${tmp}/real-context" 2> /dev/null)" in
        "ssh to fixture-user@fixture-alias"|"ssh to fixture-user@box.example.test")
            ok "the real ssh -G gives the destination: $(cat "${tmp}/real-context")" ;;
        *) fail "the real ssh -G gives the destination"; sed 's/^/    /' "${tmp}/real-context" 2> /dev/null ;;
    esac
    level="$("${real_ssh}" -F "${tmp}/config" -G -q fixture-alias 2> /dev/null | sed -n 's/^loglevel //p')"
    case "${level}" in
        QUIET|SILENT) ok "the real ssh -G -q gives a log level that the wrapper reads (${level})" ;;
        *) fail "the real ssh -G -q gives a log level that the wrapper reads (got: ${level})" ;;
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

# with_line <prompt>: start the helper as the wrapper's ssh does, from the
# process that SSH_PROMPT_CONTEXT_PID names.
with_line() { bash -c 'export SSH_PROMPT_CONTEXT_PID=$$; ssh-askpass "$@"; exit $?' with_line "$@"; }

answer="$(SSH_PROMPT_CONTEXT="${context}" STUB_REPLY=answer:123456 with_line "${pin_prompt}")"
is "the answer of the dialog goes to ssh" "${answer}" "123456"
is "the dialog shows the line, then the prompt" "$(dialog_text)" "${context}"$'\n\n'"${pin_prompt}"
is "the script comes on stdin, so the text is an argument" "$(dialog name)" "-"
is "a PIN prompt hides the answer" "$(dialog kind)" ""

# The inner ssh of ProxyJump inherits the line of the outer ssh.
SSH_PROMPT_CONTEXT="${context}" SSH_PROMPT_CONTEXT_PID=1 STUB_REPLY=answer:123456 ssh-askpass "${pin_prompt}" > /dev/null
is "an ssh that only inherited the line gets the prompt alone" "$(dialog_text)" "${pin_prompt}"

SSH_PROMPT_CONTEXT="${context}" SSH_ASKPASS_PROMPT=none with_line "${touch_prompt}" > /dev/null
is "a touch notice has no answer field" "$(dialog kind)" "none"
is "a touch notice shows the line" "$(dialog_text)" "${context}"$'\n\n'"${touch_prompt}"

# ssh ends the helper when the touch is done, and the dialog must close then.
SSH_ASKPASS_PROMPT=none STUB_HOLD="${tmp}/dialog.pid" ssh-askpass "${touch_prompt}" > /dev/null 2>&1 &
helper=$!
for _ in $(seq 50); do [[ -s "${tmp}/dialog.pid" ]] && break; sleep 0.1; done
kill -TERM "${helper}"
wait "${helper}"
is "the helper exits zero when ssh ends it" "$?" 0
for _ in $(seq 20); do kill -0 "$(cat "${tmp}/dialog.pid")" 2> /dev/null || break; sleep 0.1; done
if kill -0 "$(cat "${tmp}/dialog.pid")" 2> /dev/null; then
    fail "the dialog closes when ssh ends the helper"
    kill "$(cat "${tmp}/dialog.pid")"
else
    ok "the dialog closes when ssh ends the helper"
fi

# A cancel is an answer. The helper must not ask again on the terminal, where
# it would say that no terminal is there, or wait for an answer.
SSH_ASKPASS_PROMPT=confirm STUB_REPLY=cancel ssh-askpass "Allow use of key?" > /dev/null 2> "${tmp}/err"
is "a cancelled question exits non-zero" "$?" 1
is "a cancelled question ends there" "$(cat "${tmp}/err")" ""
is "a question is a yes or no dialog" "$(dialog kind)" "confirm"
is "a prompt without the line shows the prompt alone" "$(dialog_text)" "Allow use of key?"
SSH_ASKPASS_PROMPT=confirm STUB_REPLY=yes ssh-askpass "Allow use of key?" > /dev/null
is "an accepted question exits zero" "$?" 0

STUB_REPLY=answer:yes ssh-askpass "Are you sure you want to continue connecting (yes/no/[fingerprint])? " > /dev/null
is "the host key question shows the answer" "$(dialog kind)" "visible"

dialogs="$(grep -c 'display dialog' "${STUB_SCRIPT}")"
if [[ ${dialogs} -gt 0 && "$(grep -c 'display dialog.*giving up after' "${STUB_SCRIPT}")" == "${dialogs}" ]]; then
    ok "every dialog gives up after a time"
else
    fail "every dialog gives up after a time"
fi

# A dialog that fails (an account with no screen session) or that gets no
# answer in time (the owner is at a terminal far from the screen) must not
# stop ssh: the helper asks on the terminal.
if [[ ${has_terminal} -eq 1 ]]; then
    for outcome in "STUB_EXIT=1" "STUB_REPLY=timeout"; do
        : > "${tmp}/answer"
        # shellcheck disable=SC2016  # the inner bash expands $1, $2, and $?
        env "${outcome}" TERMINAL_INPUT=$'654321\n' python3 "${tmp}/in-terminal.py" \
            bash -c 'ssh-askpass "$1" > "$2"; echo "status=$?"' fallback "${pin_prompt}" "${tmp}/answer" \
            > "${tmp}/screen" 2> /dev/null < /dev/null
        screen="$(tr -d '\r' < "${tmp}/screen")"
        is "after a dialog with ${outcome} the terminal shows the prompt" "${screen:0:${#pin_prompt}}" "${pin_prompt}"
        is "after a dialog with ${outcome} the typed answer goes to ssh" "$(cat "${tmp}/answer")" "654321"
        case "${screen}" in
            *654321*) fail "after a dialog with ${outcome} the terminal hides the PIN" ;;
            *status=0*) ok "after a dialog with ${outcome} the terminal hides the PIN" ;;
            *) fail "after a dialog with ${outcome} the helper exits zero" ;;
        esac
    done
else
    echo "skip the terminal cases of the helper: this run cannot open a terminal"
fi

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
        with_line "${pin_prompt}" > /dev/null 2> "${tmp}/err"
    is "a remote session with no terminal exits non-zero" "$?" 1
    is "a remote session opens no dialog" "$(cat "${STUB_DIALOG}")" ""
    if grep -qF "${context}" "${tmp}/err"; then ok "the error names the line"; else fail "the error names the line"; fi

    STUB_EXIT=1 ssh-askpass "${pin_prompt}" > /dev/null 2> "${tmp}/err"
    is "a failed dialog with no terminal exits non-zero" "$?" 1
    if grep -qF "no dialog and no terminal" "${tmp}/err"; then
        ok "a failed dialog goes on to the terminal"
    else
        fail "a failed dialog goes on to the terminal"
    fi
fi

if [[ ${failures} -gt 0 ]]; then
    echo "test-ssh-context: ${failures} failure(s)"
    exit 1
fi
echo "test-ssh-context: the wrapper and the askpass helper say what each prompt is for"
