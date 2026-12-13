#!/bin/bash
# The SSH config must load the private host files for every host, must let a
# host block win over a default, and must not forward the agent by default.
# `ssh -G` prints the options OpenSSH would use for a host and connects to
# nothing. The Include lines point at fixture files in a temporary folder.
# Source: https://github.com/N4M3Z/dotfiles

set -o pipefail

SOURCE_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/ssh-config.XXXXXX") || exit 1
trap 'command rm -rf "$WORKDIR"' EXIT

mkdir -p "${WORKDIR}/vendor" "${WORKDIR}/source/private_dot_ssh" "${WORKDIR}/home"
cp "${SOURCE_DIR}/private_dot_ssh/private_proxmox-fido.conf" "${WORKDIR}/source/private_dot_ssh/" || exit 1
: > "${WORKDIR}/empty.toml"
chezmoi --source "${WORKDIR}/source" --destination "${WORKDIR}/home" \
    --config "${WORKDIR}/empty.toml" --persistent-state "${WORKDIR}/state.boltdb" \
    --cache "${WORKDIR}/cache" --no-tty apply || exit 1
profile="${WORKDIR}/home/.ssh/proxmox-fido.conf"
[[ -s "${profile}" ]] || { echo "FAIL missing client profile"; exit 1; }

cat > "${WORKDIR}/hosts" <<'FIXTURE'
Host fixture-jump
    Port 2222
    ForwardAgent yes
FIXTURE
# Exercise the documented block. Resolve its nested Include in the scratch home.
awk -v profile="${profile}" '
    /^```sshconfig$/ { block = 1; next }
    /^```$/ { block = 0 }
    block && $1 == "Include" {
        if ($2 != "proxmox-fido.conf") exit 1
        print "    Include \"" profile "\""
        next
    }
    block { print }
' "${SOURCE_DIR}/docs/proxmox-access.md" >> "${WORKDIR}/hosts" || exit 1
cat >> "${WORKDIR}/hosts" <<'FIXTURE'
Host *
    ControlMaster auto
    ControlPath /tmp/example-%C
    ControlPersist 60
    IdentityAgent /tmp/example-agent
FIXTURE
sed -e "s|^Include hosts\$|Include ${WORKDIR}/hosts|" \
    -e "s|^Include vendor/\\*\$|Include ${WORKDIR}/vendor/*|" \
    "${SOURCE_DIR}/private_dot_ssh/private_config" > "${WORKDIR}/config"
if ! grep -q "^Include ${WORKDIR}/hosts\$" "${WORKDIR}/config"; then
    echo "FAIL the config has no 'Include hosts' line to point at the fixture"
    exit 1
fi

failures=0
phase=private
option() {
    local snapshot="${WORKDIR}/${phase}-$1.options"
    if [[ ! -f "${snapshot}" ]]; then
        ssh -G -F "${WORKDIR}/config" "$1" > "${snapshot}" 2> "${WORKDIR}/err" || return 1
    fi
    sed -n "s/^$2 //p" "${snapshot}"
}
expect() {
    local host=$1 name=$2 want=$3 got
    if ! got=$(option "${host}" "${name}"); then
        cat "${WORKDIR}/err" >&2
        exit 1
    fi
    if [[ "${got}" == "${want}" ]]; then
        echo "ok ${host}: ${name} ${want}"
    else
        echo "FAIL ${host}: ${name} is '${got}', expected '${want}'"
        cat "${WORKDIR}/err"
        failures=$((failures + 1))
    fi
}

# A host from the private file: its block loads, and it wins over the defaults.
expect fixture-jump port 2222
expect fixture-jump forwardagent yes
# Any other host: the defaults apply, and the agent stays on this machine.
expect fixture-other port 22
expect fixture-other forwardagent no
expect fixture-other serveraliveinterval 60
# github.com keeps its key settings.
expect github.com identitiesonly yes
expect github.com forwardagent no
expect fixture-other controlmaster auto
expect fixture-other identityagent /tmp/example-agent
for target in root@node.example.invalid root@192.0.2.10; do
    expect "${target}" user root
    expect "${target}" identitiesonly no
    expect "${target}" controlmaster auto
    expect "${target}" identityagent /tmp/example-agent
done

for host in node-admin node-spare node.example.invalid 192.0.2.10; do
    expect "${host}" user labadmin
    if [[ "${host}" == 192.0.2.10 ]]; then
        expect "${host}" hostname 192.0.2.10
    else
        expect "${host}" hostname node.example.invalid
    fi
    key=main
    if [[ "${host}" == node-spare ]]; then key=spare; fi
    # ssh -G retains the literal tilde in IdentityFile.
    expect "${host}" identityfile \~/.ssh/example-"${key}"
    expect "${host}" preferredauthentications publickey
    expect "${host}" pubkeyacceptedalgorithms 'sk-ssh-ed25519@openssh.com,sk-ecdsa-sha2-nistp256@openssh.com'
    expect "${host}" passwordauthentication no
    expect "${host}" kbdinteractiveauthentication no
    expect "${host}" identitiesonly yes
    expect "${host}" identityagent none
    expect "${host}" addkeystoagent false
    expect "${host}" forwardagent no
    expect "${host}" controlmaster false
    expect "${host}" controlpath ''
    expect "${host}" controlpersist no
    expect "${host}" stricthostkeychecking true
done

# No private host file means no new alias, identity or policy.
mv "${WORKDIR}/hosts" "${WORKDIR}/hosts.off" || exit 1
phase=public
expect node-admin hostname node-admin
expect node-admin identitiesonly no
expect github.com identitiesonly yes

if [[ ${failures} -gt 0 ]]; then
    echo "test-ssh-config: ${failures} failure(s)"
    exit 1
fi
echo "test-ssh-config: host blocks load for every host and win over the defaults"
