#!/bin/bash
# Regression tests for dot_local/bin/executable_chrome-headless. Stub browsers
# record their arguments, so most cases need no Chromium. The last case runs a
# real chrome-headless-shell when the machine has one, and is skipped otherwise.
# Source: https://github.com/N4M3Z/dotfiles

ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
SCRIPT="${ROOT}/dot_local/bin/executable_chrome-headless"
failures=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/chrome-headless.XXXXXX")"
trap 'command rm -rf "$tmp"' EXIT

# stub <path>: a fake browser that prints its own path and its arguments.
stub() {
    mkdir -p "$(dirname "$1")"
    # shellcheck disable=SC2016 # the stub expands $0 and $* when it runs
    printf '#!/bin/sh\necho "$0 $*"\n' > "$1"
    chmod +x "$1"
}

# Arguments pass through after the two sandbox flags.
stub "${tmp}/named/browser"
out="$(CHROME_HEADLESS_SHELL="${tmp}/named/browser" sh "$SCRIPT" --dump-dom 'file:///a b.html')"
if [ "$out" = "${tmp}/named/browser --single-process --disable-gpu --dump-dom file:///a b.html" ]; then
    pass "flags come first, arguments pass through"
else
    fail "flags come first, arguments pass through: ${out}"
fi

# The newest build wins by number, not by text order.
browsers="${tmp}/ms playwright"
stub "${browsers}/chromium_headless_shell-999/chrome-headless-shell-mac-arm64/chrome-headless-shell"
stub "${browsers}/chromium_headless_shell-1255/chrome-headless-shell-linux64/chrome-headless-shell"
mkdir -p "${browsers}/chromium_headless_shell-2000/chrome-headless-shell-mac-arm64"
out="$(PLAYWRIGHT_BROWSERS_PATH="$browsers" sh "$SCRIPT" about:blank)"
case $out in
    "${browsers}/chromium_headless_shell-1255/"*) pass "newest build with a binary wins" ;;
    *) fail "newest build with a binary wins: ${out}" ;;
esac

# No binary: exit 69 with a hint.
mkdir -p "${tmp}/empty"
PLAYWRIGHT_BROWSERS_PATH="${tmp}/empty" sh "$SCRIPT" about:blank >/dev/null 2>"${tmp}/err"
status=$?
if [ "$status" = 69 ] && grep -q 'playwright install chromium-headless-shell' "${tmp}/err"; then
    pass "no binary exits 69"
else
    fail "no binary exits 69 (got ${status})"
fi

# No argument: exit 64.
sh "$SCRIPT" >/dev/null 2>&1
status=$?
if [ "$status" = 64 ]; then pass "no argument exits 64"; else fail "no argument exits 64 (got ${status})"; fi

# A real build, when present, renders a page.
if CHROME_HEADLESS_SHELL='' PLAYWRIGHT_BROWSERS_PATH='' sh "$SCRIPT" --version >/dev/null 2>&1; then
    out="$(sh "$SCRIPT" --dump-dom 'data:text/html,<p>sandbox-ok</p>' 2>/dev/null)"
    case $out in
        *'<p>sandbox-ok</p>'*) pass "real build dumps the DOM" ;;
        *) fail "real build dumps the DOM" ;;
    esac
else
    echo "SKIP: no chrome-headless-shell on this machine"
fi

[ "$failures" -eq 0 ] || { echo "${failures} failed"; exit 1; }
echo "all passed"
