#!/bin/bash
# chezmoi must add each key of .chezmoidata/ssh.yaml to ~/.ssh/authorized_keys
# one time, keep every line that is already there, and set the modes that sshd
# accepts. Each case applies private_dot_ssh/modify_private_authorized_keys
# into its own scratch home with its own chezmoi state, so the real home is
# never read or written.
# Source: https://github.com/N4M3Z/dotfiles

set -o pipefail

SOURCE_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/authorized-keys.XXXXXX") || exit 1
trap 'command rm -rf "$WORKDIR"' EXIT

mkdir -p "${WORKDIR}/source/.chezmoidata" "${WORKDIR}/source/private_dot_ssh"
cp "${SOURCE_DIR}/.chezmoidata/ssh.yaml" "${WORKDIR}/source/.chezmoidata/"
cp "${SOURCE_DIR}/private_dot_ssh/modify_private_authorized_keys" "${WORKDIR}/source/private_dot_ssh/"
: > "${WORKDIR}/chezmoi.toml"

failures=0
ok() { echo "ok $1"; }
fail() { echo "FAIL $1"; failures=$((failures + 1)); }
check() {
    local name=$1
    shift
    if "$@"; then ok "${name}"; else fail "${name}"; fi
}

chezmoi_in() {
    local home=$1
    shift
    chezmoi --source "${WORKDIR}/source" --destination "${home}" \
        --config "${WORKDIR}/chezmoi.toml" --persistent-state "${home}.boltdb" \
        --cache "${WORKDIR}/cache" --no-tty "$@"
}
# The target is the folder, so chezmoi also sets the folder's mode. No --force:
# an apply that had to ask a question would stop here.
apply() { chezmoi_in "$1" apply "$1/.ssh" >> "${WORKDIR}/apply.log" 2>&1; }
# GNU stat first: BSD stat rejects -c and prints nothing.
mode() { stat -c '%a' "$1" 2> /dev/null || stat -f '%Lp' "$1"; }
has_mode() { [[ "$(mode "$1")" == "$2" ]]; }
same() { cmp -s "$1" "$2"; }

key_line=$(chezmoi_in "${WORKDIR}/none" execute-template '{{ index .ssh.authorized_keys 0 }}') \
    || { echo "FAIL .chezmoidata/ssh.yaml has no ssh.authorized_keys list"; exit 1; }
read -r key_type key_blob key_comment key_rest <<< "${key_line}"

check "the key line has a type, a key, and one comment word" \
    test -n "${key_blob}" -a -n "${key_comment}" -a -z "${key_rest}"
check "the comment is owner-yubikey" test "${key_comment}" = owner-yubikey
if [[ "${key_comment}" == *@* ]]; then fail "the comment holds no address"; else ok "the comment holds no address"; fi

# An account with no ~/.ssh: the folder and the file appear with the key alone.
home="${WORKDIR}/fresh"
mkdir "${home}"
check "apply to an account with no ~/.ssh" apply "${home}"
printf '%s\n' "${key_line}" > "${WORKDIR}/want"
check "a new file holds the key line alone" same "${home}/.ssh/authorized_keys" "${WORKDIR}/want"
check "a new ~/.ssh has mode 700" has_mode "${home}/.ssh" 700
check "a new authorized_keys has mode 600" has_mode "${home}/.ssh/authorized_keys" 600

# An account with other keys, open modes, and no newline at the end.
home="${WORKDIR}/existing"
mkdir -p "${home}/.ssh"
printf '%s\n%s\n%s' \
    '# laptop' \
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFixtureKeyOne fixture-one' \
    'command="echo hi",no-pty ssh-rsa AAAAB3NzaC1yc2EFixtureKeyTwo fixture two' \
    > "${home}/.ssh/authorized_keys"
chmod 755 "${home}/.ssh"
chmod 644 "${home}/.ssh/authorized_keys"
cp "${home}/.ssh/authorized_keys" "${WORKDIR}/before"
check "apply to an account with other keys" apply "${home}"
{ cat "${WORKDIR}/before"; printf '\n%s\n' "${key_line}"; } > "${WORKDIR}/want"
check "every other line stays and the key goes at the end" same "${home}/.ssh/authorized_keys" "${WORKDIR}/want"
check "the key is there one time" test "$(grep -cF -- "${key_blob}" "${home}/.ssh/authorized_keys")" = 1
check "an open ~/.ssh gets mode 700" has_mode "${home}/.ssh" 700
check "an open authorized_keys gets mode 600" has_mode "${home}/.ssh/authorized_keys" 600

cp "${home}/.ssh/authorized_keys" "${WORKDIR}/first"
check "a second apply runs" apply "${home}"
check "a second apply changes nothing" same "${home}/.ssh/authorized_keys" "${WORKDIR}/first"

# The key is there already, with options and another comment.
home="${WORKDIR}/held"
mkdir -p "${home}/.ssh"
printf '%s\n%s\n' \
    "no-pty ${key_type} ${key_blob} another-name" \
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFixtureKeyOne fixture-one' \
    > "${home}/.ssh/authorized_keys"
cp "${home}/.ssh/authorized_keys" "${WORKDIR}/before"
check "apply to an account that holds the key" apply "${home}"
check "a file that holds the key stays as it is" same "${home}/.ssh/authorized_keys" "${WORKDIR}/before"

# A commented line gives no access, so the key is still missing.
home="${WORKDIR}/commented"
mkdir -p "${home}/.ssh"
printf '# %s\n' "${key_line}" > "${home}/.ssh/authorized_keys"
check "apply to an account with the key in a comment" apply "${home}"
printf '# %s\n%s\n' "${key_line}" "${key_line}" > "${WORKDIR}/want"
check "a key in a comment does not count as held" same "${home}/.ssh/authorized_keys" "${WORKDIR}/want"

# The key is in the file, but no line gives a plain login with it: a
# certificate authority line, a line that runs a forced command, and a line
# with the same text as its comment.
home="${WORKDIR}/limited"
mkdir -p "${home}/.ssh"
printf '%s\n%s\n%s\n' \
    "cert-authority ${key_type} ${key_blob} fixture-authority" \
    "from=\"192.0.2.*\",command=\"/usr/bin/false\" ${key_type} ${key_blob} fixture-limited" \
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFixtureKeyOne ${key_blob}" \
    > "${home}/.ssh/authorized_keys"
cp "${home}/.ssh/authorized_keys" "${WORKDIR}/before"
check "apply to an account with the key on limited lines" apply "${home}"
{ cat "${WORKDIR}/before"; printf '%s\n' "${key_line}"; } > "${WORKDIR}/want"
check "a limited line does not count as held" same "${home}/.ssh/authorized_keys" "${WORKDIR}/want"
cp "${home}/.ssh/authorized_keys" "${WORKDIR}/first"
check "a second apply to that account runs" apply "${home}"
check "the plain line is added one time" same "${home}/.ssh/authorized_keys" "${WORKDIR}/first"

if [[ ${failures} -gt 0 ]]; then
    cat "${WORKDIR}/apply.log"
    echo "test-authorized-keys: ${failures} failure(s)"
    exit 1
fi
echo "test-authorized-keys: the key is added one time and every other line stays"
