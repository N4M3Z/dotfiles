#!/bin/bash
# Regression tests for the push checks that every jj repository gets:
# dot_local/bin/executable_jj-push-check and the `push` alias in
# dot_config/jj/config.toml. Every push goes to a local bare repository, and
# the secret is a throwaway SSH key made here. Needs jj and gitleaks.
# Source: https://github.com/N4M3Z/dotfiles

ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
failures=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
# expect <0|1> <name> <command>...: the command must exit zero, or non-zero.
expect() {
    local want=$1 name=$2 got=0
    shift 2
    "$@" >"${tmp}/out" 2>&1 || got=1
    if [ "$got" = "$want" ]; then pass "$name"; else fail "$name"; sed 's/^/    /' "${tmp}/out"; fi
}

for tool in jj gitleaks; do
    command -v "$tool" >/dev/null 2>&1 || { echo "${tool} not installed" >&2; exit 1; }
done

tmp="$(mktemp -d "${TMPDIR:-/tmp}/jj-push-check.XXXXXX")"
trap 'command rm -rf "$tmp"' EXIT

# Only the tools the checks need. prek is a stand-in that records each call
# and exits with PREK_EXIT. The home folder holds the check where the alias
# looks for it.
mkdir -p "${tmp}/bin" "${tmp}/jj-only" "${tmp}/no-prek" "${tmp}/home/.local/bin"
ln -s "$(command -v jj)" "${tmp}/bin/jj"
ln -s "$(command -v jj)" "${tmp}/jj-only/jj"
ln -s "$(command -v jj)" "${tmp}/no-prek/jj"
ln -s "$(command -v gitleaks)" "${tmp}/bin/gitleaks"
ln -s "$(command -v gitleaks)" "${tmp}/no-prek/gitleaks"
printf '#!/bin/sh\necho "$*" >> "$PREK_LOG"\nexit "${PREK_EXIT:-0}"\n' > "${tmp}/bin/prek"
chmod +x "${tmp}/bin/prek"
cp "${ROOT}/dot_local/bin/executable_jj-push-check" "${tmp}/home/.local/bin/jj-push-check"
chmod +x "${tmp}/home/.local/bin/jj-push-check"
cp "${ROOT}/dot_config/jj/config.toml" "${tmp}/jj.toml"

export PATH="${tmp}/bin:/usr/bin:/bin" HOME="${tmp}/home" PREK_LOG="${tmp}/prek.log"
export GIT_CONFIG_GLOBAL="${tmp}/gitconfig" GIT_CONFIG_NOSYSTEM=1 JJ_CONFIG="${tmp}/jj.toml"
: > "$GIT_CONFIG_GLOBAL"
: > "$PREK_LOG"
ssh-keygen -q -t ed25519 -N '' -C throwaway -f "${tmp}/key"

origin="${tmp}/origin.git"
work="${tmp}/work"
git init -q --bare "$origin"
jj git init --colocate "$work" >/dev/null 2>&1
(cd "$work" && jj git remote add origin "$origin")

check() { (cd "$work" && "${HOME}/.local/bin/jj-push-check" "$@"); }
alias_push() { (cd "$work" && jj push "$@"); }
on_origin() { git --git-dir="$origin" rev-parse -q --verify "$1" >/dev/null; }
# commit <message>: describe the working copy and start the next change.
commit() { (cd "$work" && jj commit -m "$1") >/dev/null 2>&1; }
bookmark() { (cd "$work" && jj bookmark "$@") >/dev/null 2>&1; }

echo one > "${work}/a.txt"
commit 'a clean commit'
bookmark create main -r @-
expect 0 'a clean new bookmark passes' check -b main
expect 1 'a missing gitleaks stops the push' env PATH="${tmp}/jj-only:/usr/bin:/bin" \
    bash -c "cd '$work' && '${HOME}/.local/bin/jj-push-check' -b main"
expect 0 'the alias pushes a clean bookmark' alias_push -b main
expect 0 'that bookmark reached the remote' on_origin refs/heads/main
expect 0 'nothing to push passes' check -b main

# jj names the workspace for the alias, so the shell can stand anywhere.
echo flag > "${work}/flag.txt"
commit 'a commit pushed from another folder'
bookmark create elsewhere -r @-
expect 0 'the alias takes a repository flag from another folder' \
    bash -c "cd '$tmp' && jj -R '$work' push -b elsewhere"
expect 0 'that bookmark reached the remote' on_origin refs/heads/elsewhere

cp "${tmp}/key" "${work}/deploy.key"
commit 'a commit with a private key'
expect 1 'a revision pushed by change id is scanned' check --change @-
bookmark create leak -r @-
expect 1 'a bookmark with a private key stops' check -b leak
expect 1 'the alias does not push it' alias_push -b leak
expect 1 'that bookmark did not reach the remote' on_origin refs/heads/leak

# A second remote takes the key by a push that skips the check. A copy there
# does not excuse the scan: a private remote can hold what a public one must not.
git init -q --bare "${tmp}/backup.git"
(cd "$work" && jj git remote add backup "${tmp}/backup.git" && jj git push --remote backup -b leak \
    && jj bookmark track leak@origin) >/dev/null 2>&1
expect 0 'the push plan for the first remote is readable' \
    bash -c "cd '$work' && jj git push --dry-run --remote origin -b leak"
expect 1 'a copy on another remote does not excuse the scan' check --remote origin -b leak

# The remote takes the key by a push that skips the check. Only commits that
# the remote does not have are scanned, so a clean commit above it passes.
(cd "$work" && jj git push -b leak) >/dev/null 2>&1
echo two > "${work}/b.txt"
commit 'a clean commit above the key'
bookmark move leak --to @-
expect 0 'a commit the remote already has is not scanned again' check -b leak
bookmark delete leak
expect 0 'a deletion passes' check --deleted

# A push plan that the check cannot read. The stand-in jj prints one.
mkdir -p "${tmp}/fake"
printf '#!/bin/sh\ncase "$*" in "workspace root") pwd ;; *) printf "Changes to push to origin:\\n  tag: v1 [something new]\\n" ;; esac\n' \
    > "${tmp}/fake/jj"
chmod +x "${tmp}/fake/jj"
expect 1 'a plan line it cannot read stops the push' env PATH="${tmp}/fake:${PATH}" \
    bash -c "cd '$work' && '${HOME}/.local/bin/jj-push-check' -b main"

# prek runs only where the repository has a check configuration.
expect 0 'prek does not run without a check configuration' test ! -s "$PREK_LOG"
(cd "$work" && jj new main) >/dev/null 2>&1
echo 'repos: []' > "${work}/.pre-commit-config.yaml"
commit 'a check configuration'
bookmark create checked -r @-
PREK_EXIT=1 expect 1 'a failing pre-push check stops the push' check -b checked
expect 0 'prek ran the pre-push stage' grep -q -- '--stage pre-push' "$PREK_LOG"
expect 1 'a check configuration with no prek stops the push' env PATH="${tmp}/no-prek:/usr/bin:/bin" \
    bash -c "cd '$work' && '${HOME}/.local/bin/jj-push-check' -b checked"
expect 0 'passing checks let the push go' alias_push -b checked
expect 0 'that bookmark reached the remote' on_origin refs/heads/checked

# A repository's own push script takes the push after the secret scan, and
# runs its own checks: the check leaves prek to it.
mkdir -p "${work}/.githooks"
printf '#!/bin/sh\necho "$*" > "%s"\n' "${tmp}/own-script" > "${work}/.githooks/jj-push"
chmod +x "${work}/.githooks/jj-push"
commit 'a push script'
bookmark move checked --to @-
: > "$PREK_LOG"
expect 0 'the alias hands the push to the repository script' alias_push -b checked
expect 0 'the repository script ran' test -s "${tmp}/own-script"
expect 0 'the check left prek to the repository script' test ! -s "$PREK_LOG"
cp "${tmp}/key" "${work}/second.key"
commit 'a private key in a repository with a push script'
bookmark move checked --to @-
: > "${tmp}/own-script"
expect 1 'the secret scan still stops the push there' alias_push -b checked
expect 0 'the repository script did not run' test ! -s "${tmp}/own-script"

# A workspace that is not colocated keeps its git repository inside .jj.
plain="${tmp}/plain"
jj git init --no-colocate "$plain" >/dev/null 2>&1
(cd "$plain" && jj git remote add origin "$origin")
echo plain > "${plain}/c.txt"
(cd "$plain" && jj commit -m 'a clean commit' && jj bookmark create plain-clean -r @-) >/dev/null 2>&1
expect 0 'a clean bookmark passes where the workspace is not colocated' \
    bash -c "cd '$plain' && '${HOME}/.local/bin/jj-push-check' -b plain-clean"
cp "${tmp}/key" "${plain}/deploy.key"
(cd "$plain" && jj commit -m 'a private key' && jj bookmark create plain-leak -r @-) >/dev/null 2>&1
expect 1 'a private key stops the push where the workspace is not colocated' \
    bash -c "cd '$plain' && '${HOME}/.local/bin/jj-push-check' -b plain-leak"

echo
if [ "$failures" -eq 0 ]; then echo "all tests passed"; else echo "${failures} test(s) failed"; exit 1; fi
