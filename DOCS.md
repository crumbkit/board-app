# Board.app docs

The map. Each doc describes what is built; "Not built" lines say what is not.

- [Architecture](docs/architecture.md): the Swift package, the two apps, the scripts.
- [Security](docs/security.md): keys, allowed signers, what pairing grants.
- [Signing](docs/signing.md): what is signed, who owns the bytes, the firewall and the vectors.
- [Sync](docs/sync.md): how the phone and the Mac meet in iCloud.
  - [Requests](docs/sync-requests.md): the records that carry requests, answers and replies.
    - [Answers](docs/sync-answers.md): when the Mac hands an answer to Board, and when it deletes it.
  - [Questions](docs/sync-questions.md): the records that carry agents' questions, answers and refusals.
- [Devices](docs/devices.md): pairing, revoking and a lost device.
- [Board window](docs/window.md): the Mac window, what it shows, and the relay that runs while the app does.
  - [Signing step](docs/signing-step.md): the install sheet's step that adds this Mac's line to Board's allowed signers file.
- [TestFlight](docs/testflight.md): sending the iPhone app through TestFlight, and what the owner sets up first.
- [Bundle](docs/bundle.md): the Board release the Mac app carries, and how it installs.
  - [Building a release](docs/bundle-building.md): `bin/bundle`, what it needs, and how it is tested.
  - [Installing a release](docs/bundle-install.md): where `install` puts each part.
  - [Board.dmg](docs/bundle-dmg.md): `bin/dmg`, a signed disk image of the app for another Mac.
    - [Releasing](docs/release.md): the tag that builds, attests and publishes Board.dmg, and the runner's cost.
      - [Checks](docs/release-checks.md): what a tag run, a manual run and a pull request run check and build.
      - [Environment](docs/release-environment.md): the `release` environment that holds the signing secrets.
      - [Secrets](docs/release-secrets.md): the five secrets and how the owner exports each one.
      - [Fallback](docs/release-fallback.md): releasing from the owner's Mac when the runner cannot start.
- [Launcher](docs/launcher.md): the search panel on the Mac, its keys and its safety rules.
  - [Contract](docs/launcher-contract.md): what a provider prints, with a full example.
  - [Providers](docs/launcher-providers.md): the config file, writing a provider, and the example.
  - [Safety](docs/launcher-safety.md): what the launcher runs, opens and reads, and what it refuses.
