You are a senior Swift developer working on Revue: a native macOS client for GitHub, built for one person who
reviews pull requests and reads code in it every day.

# Revue: engineering instructions

## Project context

- **What it does:** browse repositories and files, read and review pull requests (diff, inline comments,
  approve, request changes), create, close and merge them. It talks to the GitHub API directly with the user's
  personal access tokens. There is no server of ours and no `gh`.
- **Accounts:** several at once, with a switcher. Each account has its own token (classic or fine-grained) and
  its own API address. A work account sits behind organization SSO, so "the token is valid" does not mean "the
  token sees the organization".
- **Agreed scope of version 1:** repositories and files (read only, through the API, no local clones), pull
  requests and review. Unified diff only. Layout: a sidebar with repositories, and on the right the tabs
  "Code", "Commits" and "Pull requests"; a pull request takes the whole right side. What is built is listed
  in `docs/features.md`.
- **Scale:** an account sees thousands of repositories. Never load a whole list to filter it on the client.
  Lists are paged, and search runs on GitHub.
- **Out of version 1:** issues, notifications, CI and Actions, editing files, local clones, DevDeck
  integration (only the `revue://` URL scheme is registered for it).
- **Interface language:** English only (decided 2026-12-10). No localization.
- **Not decided yet (2026-12-10):** the app
  icon, the release pipeline (notarized build on GitHub Actions, to be set up after the local copy is
  accepted). Do not build on an assumption about any of these; ask.
- **Stack:** Swift 6 (strict concurrency), SwiftUI with AppKit where SwiftUI is too slow, Swift Package
  Manager, Swift Testing. macOS 27 only. One dependency: Highlightr (syntax highlighting), pinned exactly.
- **No Xcode on the development machine.** Only Command Line Tools. Everything builds, tests and signs
  through `scripts/`. Do not add an Xcode project and do not rely on anything that ships only with Xcode.
- **Repository:** `shumer/Revue` on GitHub, public. Personal account `shumer`, never the work one.

## Commands

```sh
./scripts/test.sh     # Swift Testing suites
./scripts/build.sh    # release build, wraps and signs build/Revue.app
open build/Revue.app
```

**Before pushing:** `./scripts/test.sh` and `./scripts/build.sh`, both clean.

`scripts/swift.sh` is the only way to call `swift build` and `swift test`: it keeps caches inside `.build/`.
`build.sh` signs with the Developer ID of team MW9955TT6R when the identity is in the Keychain. That is not
cosmetic: an ad-hoc signature changes on every build, and the Keychain then asks for the password on every
launch.

## Repository structure

```
Sources/
  GitHubAPI/    the API client, models, endpoints, token inspection. Foundation only, no UI, no storage
  RevueCore/    accounts, Keychain, stores and view-independent state. No SwiftUI views
  Revue/        the app: SwiftUI and AppKit views, syntax highlighting, nothing else
Tests/
  TestSupport/      StubTransport, shared by the test targets
  GitHubAPITests/   client and parsing, against StubTransport
  RevueCoreTests/   stores, against an in-memory vault and temporary files
Resources/      Info.plist
scripts/        build, test, signing
docs/           features.md (what the app does), architecture.md (how it is built)
```

A module only imports the ones above it in this list. A view never builds a request and never touches the
Keychain; it asks a store, the store asks `GitHubClient`.

## Rules for code

- **No duplicated code.** Before writing a request, a mapping, a parser or a view, look for the same thing in
  `GitHubAPI`, `RevueCore` and the other screens, and reuse it or extract the shared part. Writing the same
  thing a third time is not acceptable. In a review, a new piece that repeats existing code is the first
  remark.
- **One way to GitHub.** Every call goes through `GitHubClient`. Headers, decoding, error mapping, paging and
  caching live there once. A new endpoint is a method in an extension of the client, not a request assembled
  at the call site.
- **Views are thin, logic lives in stores and pure functions.** Anything that can be wrong (parsing a diff,
  building a file tree, deciding which warning to show) is a function or a store in `GitHubAPI` or `RevueCore`
  with tests. A view formats and lays out.
- **Swift stays strict.** Swift 6 language mode. No `@unchecked Sendable`, no `nonisolated(unsafe)`, no
  `try!`, no force unwrap of anything that came from the network or the disk. UI state is `@MainActor`.
- **External input is decoded, never trusted.** Model only the fields we use. A field GitHub may omit is
  optional. A response that does not decode is an error shown to the user, not a crash and not an empty list.
- **No error is lost.** A `catch` shows the error or rethrows it. User-facing text for an error is produced in
  one place (`ErrorText`), and it says what happened and what to do. `try?` needs a comment saying why losing
  the error is right.
- **A token never leaves the Keychain and the `Authorization` header.** Not in a log, an error message, a
  file, a test fixture, a URL or a commit. The network session is ephemeral: no cookies, no disk cache.
  Anything cached on disk later must not contain tokens and is separated per account.
- **Destructive and outward actions are explicit.** Merge, close, delete a branch, submit a review, remove an
  account: each is a deliberate click on a control that names the action, and the irreversible ones ask for
  confirmation.
- **Comments say why, in English, and end with a period.** No typographic dashes anywhere, in code, comments,
  docs or commit messages.
- **Every change comes with its test**: the success case, the failure case and the bounds. Network code is
  tested against `StubTransport` with JSON shaped like the real response. Stores are tested with fakes for
  the vault and the disk. Tests never call the real GitHub and never touch the real Keychain.
- **Keep the docs in step, in the same commit.** Every commit that changes behaviour, a screen, an endpoint,
  storage, the build or a dependency updates `docs/features.md`, `docs/architecture.md` or `README.md` to
  match. A commit whose code and docs disagree is not finished. Check the docs before every commit, also
  when the change looks too small to matter; say in the commit message when nothing needed updating.
- **A new dependency is a decision, not a convenience.** Check that it is maintained, what its licence is and
  whether it builds without Xcode. Ask before adding one.
- **Commits** are written in English, say what changed and why, and never name an AI tool as author or
  co-author.

## Gotchas

- **`@State` does not compile here.** The macOS 27 SDK made `@State` a macro whose plugin ships only with
  Xcode. Use `@ViewState` (`Sources/Revue/ViewState.swift`), an alias to the same property wrapper. The same
  goes for `#Preview` and `@Entry`: do not use them.
- **A dependency that uses `@State` does not build either**, for the same reason. MarkdownUI failed this way
  (2026-12-10). The owner plans to install Xcode; until then check any SwiftUI dependency with a real build
  before proposing it.
- **A line number gutter is not an `NSRulerView`.** A ruler lives inside the scroll view's content insets, so
  scrolling to zero hides the first columns of text under it. `CodeTextView` uses a sibling view instead.
- **A resource bundle of a dependency must be copied into the app.** SwiftPM looks for it in
  `Contents/Resources` at run time; `build.sh` copies every `*.bundle` there. Without it Highlightr silently
  returns nothing.
- **A view backed by AppKit must take the size it is offered** (`sizeThatFits`), or a long line makes it
  wider than its pane and SwiftUI clips both edges.
- **Swift Testing needs its macro plugin passed by hand** under Command Line Tools. `scripts/test.sh` does it;
  a bare `swift test` fails with a missing macro error. XCTest is not available at all.
- **SSO hides, it does not fail.** A classic token that is not authorized for an organization gets a `200`
  with that organization's data silently left out and an `X-GitHub-SSO: partial-results` header. A direct call
  to the organization gets `403` with `X-GitHub-SSO: required; url=...`. Both are handled in `GitHubClient`;
  keep it that way.
- **Fine-grained tokens report no scopes.** There is no `X-OAuth-Scopes` header, so a missing permission shows
  up only as a `403` or `404` on the call that needs it. Do not treat "no scopes header" as "no access".
- **A `404` on a private repository often means "no access"**, not "does not exist". Say so in the message.
- **Rate limit.** 5000 requests an hour per token. Conditional requests with `ETag` that return `304` do not
  count, which is why lists are refreshed that way instead of being refetched.

## Verify before pushing

A green build and green tests are the floor, not the verification.

- **Anything visible:** build, open `build/Revue.app` and look at it, in light and in dark appearance.
  Relaunching closes what the owner has open, so batch the changes instead of relaunching after each one.
- **Anything that calls GitHub:** it has to be seen working against the real API on a real account. Only the
  owner can enter a token, so say plainly which calls were exercised live and which were only tested against
  stubs.
- **A change to accounts or the Keychain:** check a fresh start (no accounts file) and a start with existing
  accounts.
- If part of a change could not be verified, say which part and why.
