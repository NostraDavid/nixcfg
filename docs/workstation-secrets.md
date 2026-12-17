# Workstation secrets

Keep plaintext, age identities and local encrypted state outside the checkout.
Use runtime file paths in Nix. Interpolating a Nix path can copy the file into
the store. A full `nix config show` can expose locally configured tokens.

## GitHub and Cachix

Use the system keyring for GitHub CLI. Check the storage location with
`gh auth status --hostname github.com`. Keep credentials out of shell startup
files. Flake updates and the security report's initial archive read a token from
an inherited pipe. Package discovery and the scanners do not need a keyring
token. Release updaters using `gh api` use the CLI's own login.

The Cachix API recipes read `CACHIX_AUTH_TOKEN` or the local Cachix Dhall
configuration. They send the header to curl on standard input. Keep the local
configuration private to your user.

## Wodan maintenance key

Run `just secrets-check` for the offline test. It builds the Home Manager
installer for a temporary home, then creates disposable SSH and age keys. It
checks file permissions, reinstall, rotation, rejection of the old key and
recovery without the workstation identity.

The [OpenBao maintenance feature](../features/openbao-backup/_secrets.nix)
applies only to Wodan. The SSH public key and remote permissions stay the same.
The four user services wait for sops-nix. Until enrollment, the encrypted file
is absent and systemd skips the installer.

| Path relative to home                                 | Purpose                                                        |
| ----------------------------------------------------- | -------------------------------------------------------------- |
| `.config/nixcfg/age/wodan.txt`                        | Local age identity, mode 0600                                  |
| `.local/state/nixcfg/secrets/openbao-maintenance.enc` | SOPS binary document, mode 0600                                |
| `.ssh/openbao-maintenance`                            | After enrollment, a link to the current runtime key, mode 0400 |

This protects a backup of the encrypted document only if the age identity is
kept separately. Anyone who controls the user account can use the key. Keep the
existing OpenBao backup identity independent of both age identities.

### Enroll

1. Activate the Wodan configuration and verify that the existing SSH key and its
   `.pub` file match. Keep the independent recovery medium mounted only during
   enrollment or recovery.
2. Use a dedicated age identity on that medium, owned by your user with
   mode 0600. To create one, use `age-keygen -o "$recovery"` where `recovery` is
   an absolute path on the medium.
3. Run `just secrets-enroll-openbao "$recovery"`. The recipe verifies both
   decryption paths byte for byte before publishing the local document. The
   installer replaces the original SSH file with a link. The recipe verifies its
   permissions and public key.
4. Back up the encrypted document independently of the workstation. Disconnect
   the recovery medium. Check `openbao-maintain check` after activation and once
   more after a fresh login.

### Recover or rotate

Restore the encrypted document from backup if needed. If the machine age
identity is lost, generate its replacement at the configured path after securing
any old copy. Use the independent recovery identity to rotate the SOPS data key
and replace the old recipient. Use the old public recipient from the document
metadata and keep the recovery recipient.

```bash
key="$HOME/.config/nixcfg/age/wodan.txt"
file="$HOME/.local/state/nixcfg/secrets/openbao-maintenance.enc"
SOPS_AGE_KEY_FILE="$recovery" sops rotate --in-place \
  --input-type binary --output-type binary \
  --rm-age "$old_recipient" --add-age "$(age-keygen -y "$key")" "$file"
systemctl --user restart sops-nix.service
openbao-maintain check
```

Keep the previous encrypted copy until recovery succeeds and refresh the backup
afterwards. A Nix rollback cannot rewind external state. If the SSH key may have
been exposed, rotate the SSH key itself using the maintenance procedure in the
infrastructure repository.
