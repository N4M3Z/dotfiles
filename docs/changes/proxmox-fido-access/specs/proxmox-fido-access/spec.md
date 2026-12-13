# Proxmox FIDO access

## ADDED Requirements

### Requirement: Private hosts opt into hardware authentication

The optional SSH profile MUST restrict authentication to FIDO public keys. It MUST disable agent use, forwarding and connection sharing.
The private host block MUST supply the destination, account and identity.

#### Scenario: Main and spare keys

- **WHEN** the administrator selects either example alias
- **THEN** OpenSSH selects only the corresponding identity and requires a verified host key
- **AND** a later default cannot enable a shared control path

#### Scenario: Direct access

- **WHEN** the administrator uses the example DNS name or numeric address
- **THEN** OpenSSH selects the main identity and retains the requested destination

#### Scenario: Explicit recovery login

- **WHEN** the administrator requests root explicitly on the same host name or address
- **THEN** the personal profile leaves the recovery user's authentication settings unchanged

#### Scenario: No private configuration

- **WHEN** the private host file is absent
- **THEN** the example alias has no destination mapping and the existing GitHub settings remain in force
