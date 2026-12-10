# Revue

A native macOS client for GitHub: browse repositories and files, read and review pull requests.
It talks to the GitHub API directly with your personal access tokens. No server, no `gh`.

Status: early. Accounts, the repository browser and pull requests (lists, diff, review, create, merge, close) work; polish is next.
What exists today is listed in [docs/features.md](docs/features.md).

## Build and run

Requirements: macOS 27 and Xcode 27, installed and selected with `xcode-select`. There is no Xcode project;
Xcode is needed only for the macro plugins of its toolchain, which a dependency uses.

```sh
./scripts/test.sh     # unit tests
./scripts/build.sh    # builds and signs build/Revue.app
open build/Revue.app
```

To publish a release that installed copies will offer as an update, raise the number in `VERSION`, write
what is in it into `docs/releases/v<VERSION>.md`, commit, push and run `./scripts/release.sh`. It creates the
GitHub release with those notes; the Release workflow builds, signs, notarises and attaches the app, and
adds how to install it to the notes.

`build.sh` signs with a Developer ID from the Keychain when it finds one, otherwise ad hoc. With an ad hoc
signature the Keychain asks for access to the stored tokens after every rebuild.

## Documentation

- [docs/features.md](docs/features.md): what the app does, screen by screen, and what is not built yet.
- [docs/architecture.md](docs/architecture.md): modules, data flow, storage, how GitHub is called.
- [CLAUDE.md](CLAUDE.md): engineering rules for anyone, human or AI, who changes the code.
