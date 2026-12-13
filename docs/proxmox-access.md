# Proxmox access with two YubiKeys

Use a personal Debian account for daily administration. Keep a working root session and the physical console available throughout these checks.
The examples use a fictional host, address, account and key filenames. Replace them locally.

| Access | What authorizes it |
| --- | --- |
| Proxmox web UI | A Proxmox role, the PAM password and a registered second factor |
| SSH | A public key on the server and its matching hardware key on the client |
| sudo | Debian group membership, the local sudo policy and normally the user's password |

WebAuthn does not protect SSH or sudo. The same physical keys can hold separate credentials for each purpose.
Only the [client profile](../private_dot_ssh/private_proxmox-fido.conf) deploys through chezmoi. The owner performs the server steps manually.

## Prepare the account on the node

1. Verify the node name with `hostname`. Inspect the existing Linux account, home folder and Proxmox users.
2. For a new account with an unused home path, run `useradd --create-home --user-group --shell /bin/bash labadmin`.
   Confirm that `passwd -S labadmin` shows `L`. Keep the password locked until SSH rejects password login.
3. If sudo is absent, review `apt-get --simulate install sudo`. If the plan is acceptable, run `apt-get --no-remove install sudo`.
4. To grant full host administration, run `usermod --append --groups sudo labadmin`.
   Verify the group with `id labadmin`. Check the policy with `sudo -l -U labadmin`. This grants root privileges after authentication.

## Restrict SSH before assigning a password

Record the current root settings with `sshd -T -C user=root`. Check that the server includes `/etc/ssh/sshd_config.d/*.conf`.
Create a new file in that directory for the personal account. Preserve existing files.
Use the exact case of the Linux login in this [OpenSSH server rule](https://man.openbsd.org/sshd_config#Match).

```text
Match User labadmin
    AuthenticationMethods publickey
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PubkeyAuthOptions touch-required
    PubkeyAcceptedAlgorithms sk-ssh-ed25519@openssh.com,sk-ecdsa-sha2-nistp256@openssh.com
```

1. Run `sshd -t`. Compare the root settings with the original output.
2. Run `sshd -T -C user=labadmin`. Verify every option above and `PubkeyAuthentication yes`.
   Include the actual client address and hostname in `-C` if other rules depend on them.
   Check any existing user allowlist before enabling personal SSH access.
3. If a check fails, move only the new file outside the include pattern. Check the original configuration again.
4. After the checks pass, run `systemctl reload ssh.service`. Verify a fresh recovery login while the original session stays open.
5. Before assigning a password, check the methods that the server offers. First verify the host key as described below.
   Run `ssh -v -o BatchMode=yes -o PreferredAuthentications=none -o ControlPath=none labadmin@node.example.invalid`.
   Expect a refusal with only `publickey` available. A connection error does not verify this restriction.

## Configure the SSH client

Install the client profile before adding the private block. OpenSSH silently skips a missing include.
Use OpenSSH with FIDO support. Verify the server host key against its fingerprint at the physical console.
Store the verified key in the client's known hosts for each destination, including the direct address.

Create one [SSH credential](https://man.openbsd.org/ssh-keygen#FIDO_AUTHENTICATOR) per physical key.
Connect only the intended key for each command. Choose unused filenames. Keep the key handles private.

```sh
ssh-keygen -t ed25519-sk -f ~/.ssh/example-main
ssh-keygen -t ed25519-sk -f ~/.ssh/example-spare
```

Use `ecdsa-sk` if the key lacks Ed25519 support. Install only the two public keys for the intended Linux account.
Preserve existing authorized keys. The repository's shared authorized key list grants access across machines. Keep these keys out of it.

Place this example before broader defaults in `dotfiles-private/ssh/hosts`.
The user match preserves the existing settings for an explicit `root@` login.
Keep the direct address independent of DNS. Exclude these destinations from other `IdentityFile` rules because OpenSSH accumulates identities.

```sshconfig
Host node-admin node-spare
    HostName node.example.invalid

Host node-admin node-spare node.example.invalid 192.0.2.10
    User labadmin

Match originalhost node-admin,node.example.invalid,192.0.2.10 user labadmin
    IdentityFile ~/.ssh/example-main

Match originalhost node-spare user labadmin
    IdentityFile ~/.ssh/example-spare

Match originalhost node-admin,node-spare,node.example.invalid,192.0.2.10 user labadmin
    Include proxmox-fido.conf
```

Check each alias, name and address with `ssh -G` before connecting. Expect the intended user, one identity and no active control path.
Compare `ssh -G root@192.0.2.10` with the original recovery settings before relying on them.
An existing [control socket](https://man.openbsd.org/ssh_config#ControlPath) can bypass a new touch even with `ControlMaster no`.
The profile disables connection sharing and agent use. The server requires a touch for each new connection.

Test `ssh node-admin hostname` twice, then `ssh node-spare hostname` with only the spare attached.
Verify a fresh touch and the intended node each time. Check the accepted key fingerprint in the server log.
Keep root access separate. Changing the client user alone does not provision a root SSH key.

## Enable the Proxmox account and WebAuthn

1. After verifying the SSH restriction, set the password locally with `passwd labadmin`.
   Test `sudo -k` and `sudo whoami` in a fresh personal session. Expect `root` after authentication.
2. Under **Datacenter > Permissions > Users**, add the matching Linux name in the **Linux PAM** realm.
   Verify the account suffix `@pam`. Linux groups do not grant Proxmox roles.
3. Use a stable private DNS name with a trusted HTTPS certificate. DNS resolution alone does not prove a VPN route.
   A DNS-01 challenge needs no public address record or inbound port. Keep a direct management URL for recovery.
4. Inspect **Datacenter > Options > WebAuthn Settings**. Preserve existing settings and factors.
   Changing the ID breaks existing registrations. For an empty configuration, use the primary browser origin, including any nondefault port.
   This [example](https://pve.proxmox.com/pve-docs/datacenter.cfg.5.html) assumes standard HTTPS and excludes subdomains.

   ```sh
   pvesh set /cluster/options --webauthn 'rp=example,origin=https://admin.example.invalid,id=admin.example.invalid,allow-subdomains=0'
   ```

5. Under **Datacenter > Permissions > Two Factor**, select the personal account. Choose **Add > WebAuthn**.
   Select **Security Key** in the browser. Register the main key and spare separately with distinct descriptions.
6. Add a separate TOTP secret and recovery codes for that account. Store them securely outside the node.
   Verify both keys separately in fresh sessions before granting the intended Proxmox permissions.
7. For full Proxmox administration, grant the **Administrator** role at `/` with propagation.
   Confirm the scope in a new session. Some operations still require `root@pam`.
8. Repeat the [second factor](https://pve.proxmox.com/pve-docs/chapter-pveum.html#pveum_tfa_auth) registrations and tests for `root@pam`.
   Each account needs its own registrations and recovery codes. Preserve existing working factors.

Verify that a password alone cannot complete web login for either account.
Test TOTP and one recovery code per account. Mark each consumed code as used.
Test the alternate host with TOTP if it falls outside the WebAuthn ID. Verify its certificate before entering credentials.
Keep the original session until both accounts pass. If a test fails, use that session or the console to correct only the affected entry.
