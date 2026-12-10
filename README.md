# Revue

A native macOS client for GitHub: browse repositories and files, read and review pull requests.
It talks to the GitHub API directly with your personal access tokens. No server, no `gh`.

Status: early. Accounts, the repository browser, pull requests with diff and review work; creating and merging pull requests are next.
What exists today is listed in [docs/features.md](docs/features.md).

## Build and run

Requirements: macOS 27 and the Command Line Tools. Xcode is not needed.

```sh
./scripts/test.sh     # unit tests
./scripts/build.sh    # builds and signs build/Revue.app
open build/Revue.app
```

`build.sh` signs with a Developer ID from the Keychain when it finds one, otherwise ad hoc. With an ad hoc
signature the Keychain asks for access to the stored tokens after every rebuild.

## Documentation

- [docs/features.md](docs/features.md): what the app does, screen by screen, and what is not built yet.
- [docs/architecture.md](docs/architecture.md): modules, data flow, storage, how GitHub is called.
- [CLAUDE.md](CLAUDE.md): engineering rules for anyone, human or AI, who changes the code.
