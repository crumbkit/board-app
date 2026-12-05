# Security

## Keys

- Each device has its own P-256 key in its Secure Enclave. Signing needs
  Touch ID or Face ID (`biometryCurrentSet`), so enrolling a new finger or
  face makes the key unusable.
- The Mac's key blob is `~/.config/board/secure-enclave-key`; the
  phone's is in the app's Application Support. A blob is useless on any
  other chip. No key is synced.

## Allowed signers

- Board checks approvals, the owner's own writes and orders against
  `~/.config/board/allowed_signers`, with principal `owner`. For one more
  release it also admits an order whose key only
  `~/.config/attention/allowed_signers` lists.
- A paired device gets one line, limited by `namespaces=` to agent requests,
  orders or both. [Signing](signing.md) names the namespaces.
- No device may sign the owner's own protected writes. A phone paired
  before devices lost that permission keeps it until it pairs again.
- The line ends in `board-app/device/<id>`. Pairing again replaces every
  line in Board's file with that label or the phone's key and deletes them
  from attention's, and removing the phone deletes them from both files;
  every other line stays.
- The Mac writes after Touch ID, following a symlink and keeping the
  mode: it writes a file beside the old one and renames it over it. It
  refuses a file it cannot read, and a Board file that group or others may
  write or that neither the user nor root owns, even one already holding the
  line. Attention's older file is refused only when it holds the phone's line.
- A device id must be a UUID, so it cannot carry a newline or space into a
  line.
- A phone's key is replaced only when its blob is rejected while the phone
  is unlocked both before the load and after it fails, such as after a
  restore onto another phone. A rejection is a CryptoKit error or
  CryptoTokenKit's corruptedData error, code -3, which a Secure Enclave
  blob from another chip is reported to raise. A -3 raised for a passing
  reason while the phone is unlocked also replaces the key, and the owner
  then pairs again. Any other failure to read or load the blob, such as one
  while the phone is locked, is shown as an error and leaves the blob, so
  the next attempt can use it. The blob is kept out of backups.

- The Mac's own line admits approvals, the owner's own writes under
  `effects/` and orders. The install sheet adds it after Touch ID
  ([signing step](signing-step.md)), as `bin/setup` does.

## Known gaps

- Any program running as the owner can edit the allowed signers file.
  Only the sandbox an agent runs in stops that.
- Whoever can write the owner's iCloud zone can refuse a request, but not
  approve one.
- Any program running as the owner can edit `~/.config/board/launcher.json`
  and so choose what the launcher runs. Board.app refuses the file only
  when someone else could write it ([launcher safety](launcher-safety.md)).
