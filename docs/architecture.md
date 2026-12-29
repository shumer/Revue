# Architecture

Updated in the same commit as the change it describes.

## Modules

```
Sources/
  GitHubAPI/    GitHubClient, models, endpoints, token inspection. Foundation only.
  RevueCore/    Accounts, Keychain, stores, file tree, preferences. No views.
  Revue/        The app: SwiftUI views, AppKit code view, syntax highlighting.
Tests/
  TestSupport/      StubTransport, shared by both test targets.
  GitHubAPITests/   Client, paging, caching, endpoints.
  RevueCoreTests/   Stores, file tree, language detection.
```

A module imports only the ones above it. Views ask stores; stores ask `GitHubClient`.

## Calling GitHub

`GitHubClient` is the only code that builds requests. It owns:

- **Headers and decoding**: bearer token, API version, snake_case to camelCase, ISO 8601 dates.
- **Errors**: `401` is `unauthorized`; `403` with `X-GitHub-SSO: required` is `ssoRequired`; `403` or `429`
  with no remaining quota is `rateLimited`; the rest is `http(status, message)`.
- **Changes**: `send` (POST, PATCH, PUT, DELETE with a JSON body in snake case) and `delete`. Never cached,
  never repeated. An answer without a body (204) is fine.
- **GraphQL**: `graphQL` posts to `/graphql` (`/api/graphql` on Enterprise Server). It is used only where REST has
  nothing: review threads (no thread ids and no "resolved" in REST) and blame. A GraphQL failure arrives as `200` with
  `errors` and becomes `GitHubError.graphQL`.
- **Paging**: `list` returns a `Page` with the items, whether a next page exists, and the page count read
  from the `Link` header.
- **Conditional requests**: bodies are kept in memory by URL with their `ETag`. A `304` reuses the stored
  body and does not count against the rate limit. The cache belongs to one client, and `AccountStore` keeps
  one client per account, so nothing leaks between accounts. It is dropped when a token changes.

Endpoints are extensions of the client (`Repositories.swift`, `PullRequests.swift`, `Reviews.swift`, `PullRequestActions.swift`, `Blame.swift`). Both search endpoints
go through one `search` method. `HTTPTransport` is the seam for tests; the
real one is an ephemeral `URLSession` with no cookies and no disk cache.

Endpoints in use: `user`, `user/orgs`, `user/repos`, `orgs/{org}/repos`, `search/repositories`,
`repos/{repo}/branches`, `repos/{repo}/git/trees/{ref}`, `repos/{repo}/contents/{path}`,
`repos/{repo}/commits`, `repos/{repo}/pulls`, `search/issues`, `repos/{repo}/pulls/{number}`,
`repos/{repo}/issues/{number}/comments`, `repos/{repo}/pulls/{number}/reviews`,
`repos/{repo}/issues/{number}/events` (these three and the commits of a pull request are read whole with
`listAll`, page after page up to five pages of 100),
`repos/{repo}/commits/{sha}/check-runs` and `repos/{repo}/commits/{sha}/status` (both become one list of
`Check`, so the screen does not know which kind a check is), `repos/{repo}/check-runs/{id}` with
`/annotations`, `repos/{repo}/actions/jobs/{id}` (the steps; a job and its check run share the id) and
`repos/{repo}/actions/jobs/{id}/logs` (plain text behind a redirect, which `JobLog` in core strips of
timestamps and the terminal color codes, searches for the lines marked as errors, and `parse` turns it
into lines with their mark and the group of the runner they fold with; `CheckStore` keeps which groups are
unfolded and `JobLog.shown` makes the text of the lines on screen, which the Mac hands to `CodeTextView`
with the mark of every row, so the tints and the click on a heading are drawn by the same text view),
`repos/{repo}/actions/runs/{id}/jobs?filter=latest` (to find the new attempt of a job that was started again),
`repos/{repo}/pulls/{number}/commits`, `repos/{repo}/pulls/{number}/files`, `repos/{repo}/commits/{sha}`.

Writes: `POST repos/{repo}/pulls/{number}/reviews` (verdict, summary and inline comments at once),
`POST repos/{repo}/pulls/{number}/comments/{id}/replies`, the texts named by `CommentID`
(`PATCH` and `DELETE repos/{repo}/issues/comments/{id}` and `repos/{repo}/pulls/comments/{id}`,
`PUT repos/{repo}/pulls/{number}/reviews/{id}` for the summary of a review), and the GraphQL mutations `resolveReviewThread`
and `unresolveReviewThread`. Threads are read with the GraphQL `reviewThreads` connection.
Actions: `POST repos/{repo}/actions/jobs/{id}/rerun` and `POST repos/{repo}/actions/runs/{id}/cancel`, both
without a body.
Pull request actions: `POST repos/{repo}/pulls`, `PATCH repos/{repo}/pulls/{number}` (state, description),
`PUT repos/{repo}/pulls/{number}/merge` (with the head `sha`), `DELETE repos/{repo}/git/refs/heads/{branch}`,
`POST` and `DELETE repos/{repo}/pulls/{number}/requested_reviewers`. Draft and ready for review are the
GraphQL mutations `convertPullRequestToDraft` and `markPullRequestReadyForReview` on the node id, because
REST has no call for them. Copilot as a reviewer is GraphQL too (`CopilotReview.swift`): REST leaves bots
out of the requested reviewers, so `copilotReview(of:)` reads `reviewRequests` and
`repositoryCopilotCodeReviewSettings`, and `requestCopilotCodeReview` asks for a review with an effort. That
mutation answers `success: false` with a `failureReason` instead of an error; it becomes
`CopilotReviewRefusal`.

The rest of the side of a pull request is `PullRequestDetails.swift`: `details(of:)` is one GraphQL request
(assignees, labels, milestone, participants, the subscription, the issues it closes, the lock, what
maintainers may do), because REST has no participants, no subscription and no closing issues.
`projects(of:)` is asked apart, since a classic token needs `read:project` and the rest must not fail with
it. Changes are REST on the issue of the pull request: `POST` and `DELETE issues/{number}/assignees`,
`PUT issues/{number}/labels` (the whole list, so `PullRequestDetails.labelNames` builds it from what is
set), `PATCH issues/{number}` with `milestone` (an explicit null clears it), `PUT` and `DELETE
issues/{number}/lock`, `PATCH pulls/{number}` with `maintainer_can_modify`, and the GraphQL mutation
`updateSubscription`. The pickers read `repos/{repo}/labels` and `repos/{repo}/milestones`, once, when
first opened. In `RevueCore` this is an extension of `PullRequestStore` (`PullRequestDetailsStore.swift`):
`loadDetails` is called by the screen beside `load`, and each change reads the details back.

Reads for the pull request actions: `repos/{repo}` (allowed
merge methods, and the `parent` of a fork) and `repos/{repo}/assignees` (who can review). A pull request
from a fork is created in the original with `head` as "owner:branch"; `PullRequestRules` decides which
repositories are offered and builds that `head`.

Pull request lists come from two endpoints with different shapes (`pulls` and `search/issues`). Both are
mapped to `PullRequestSummary` inside the client, so stores and views know one row type. Neither says how
the checks and the review stand, so `PullRequestQuery.page` follows every page with one GraphQL request
(`nodes(ids:)` with the node ids of the rows: `statusCheckRollup`, `reviewDecision`,
`latestOpinionatedReviews`, `totalCommentsCount`, `reviewThreads`) and puts the answer on the rows as `PullRequestSignals`. That request is
allowed to fail: the rows then have no marks.

Releases are plain REST (`releases`, `releases/{id}`, `tags`, `releases/generate-notes`), and one model,
`Release`, serves both the Releases tab and the updater. Which release is the latest is not in the list, so
the loader of the list asks `releases/latest` next to every page; a `404` there means no published release.
What a release started comes from `actions/runs?event=release`: with `branch=<tag>` for one release, whose
runs are then turned into their jobs and shown as `Check` rows, and without it once per page of the list,
grouped by tag and summed up with `CheckSummary`. That request is allowed to fail like the other marks.
A file is attached through `GitHubClient.upload`, the only call that leaves the API host: the address comes
from the release (`upload_url`), and the token is sent only when that address is `https` on the API host
itself or, for github.com, on `uploads.github.com`. A file is read back from `releases/assets/{id}` with
`Accept: application/octet-stream`, because the public address of a file takes no token.

## State

All stores are `@MainActor @Observable` and live in `RevueCore`.

| Store | Holds | Owned by |
| --- | --- | --- |
| `AccountStore` | accounts, the selected one, clients | the app |
| `RepositoryListStore` | owners, the ten recent repositories, starred | `RootView` |
| `PagedStore<Query, Item>` | one page of any list and its query: repositories of an owner, pull requests | the list screens |
| `PullRequestStore` | one pull request, its conversation and commits | `PullRequestView` |
| `ReviewStore` | changed files with parsed diffs, review threads, pending comments, sending | `PullRequestView` |
| `CommitStore` | one commit and the parsed diffs of its files | `CommitView` |
| `CheckStore` | one check: its steps, annotations and log, starting it again and cancelling its run | `CheckView` |
| `BranchSearch` | the branches a branch picker lists: the first ones, then the ones GitHub finds for the text (GraphQL `refs` with `query`, REST only lists) | `BranchPicker` |
| `QuickOpenStore` | what quick open lists for the text typed: local matches, then the search on GitHub | `QuickOpenView` |
| `NewPullRequestStore` | the form for a new pull request | `NewPullRequestSheet` |
| `RepositoryBrowser` | branch, file tree, open file and its blame of one repository | `RepositoryView` |
| `ClaudeReviewStore` | the local clone and the review agent of each repository, and the worktrees made for reviews | the app |

"Review with Claude" is the one thing that does not go to GitHub through the client. `ClaudeReviewStore`
runs `/usr/bin/git` in the owner's clone (`config --get-regexp` for the remotes, `fetch {remote or address}
refs/pull/{n}/head {base}`, where a clone of a fork gets the address of the original built from its own,
`worktree add --detach`, later `checkout --detach` inside the worktree, `worktree remove`), with the owner's
git credentials and never with the token. `ClaudeReview` builds the prompt and the
`claude://code/new?folder=...&q=...` link, and the view opens it. For a session that exists the link is
`claude://claude.ai/epitaxy/{id}`; the Claude app drops any text in it, so the view puts the request
(`ClaudeReview.agentPrompt`) on the clipboard first. The sessions to choose from are read by `ClaudeSessions` from
`~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json`: the app's own undocumented
format, of which only the id, title, folder, last activity, archive and schedule marks are decoded. Nothing is
written there, and when nothing reads as a session the sheet says so and still takes a link. Processes are started in one place,
`Shell.run`, which the updater uses as well.

Loads are guarded against stale answers: after every `await` a store checks that the account, owner, branch,
file or page it asked for is still the current one, and drops the answer otherwise.

Shared look lives in `SharedViews.swift` and is used instead of being repeated: the text colours
`Color.added`, `.removed`, `.caution` and `.starred` (darker in light appearance, where the system green,
orange and yellow are unreadable as text), `cardStyle(tint:)` for every card, `RelativeDateText` for every
moment (relative, exact on hover), `ReloadButton` and `OpenOnGitHubButton` for the toolbars, and
`BorderedTextEditor` for every multi-line field. What a view shows but could get wrong is computed in the
core with tests: `Timeline.verdicts` (the last verdict of each reviewer), the joining of events in
`Timeline.events`, `FileTree.files(matching:)` (the file filter) and `DiffLine.indentation` (where a wrapped
line of a diff continues).

Every paged screen uses `PagedStore` with the `PagedList` and `PagerView` views; a new list is a query type
and a loader, not a new store. `Timeline.merge` turns comments and reviews into one conversation,
`Timeline.events` words the events worth a line, and `Timeline.items` puts both in order with the commits.

Nothing is pushed by GitHub, so what changes by itself is polled: `Polling.every` repeats a call until the
task of the screen is cancelled. The pull request and the check screen use it every 15 seconds, and the
stores ask GitHub only while a check is running (`refreshRunningChecks`, `refreshIfRunning`) or a review
is awaited from Copilot (`refreshAwaitedCopilot`). The lists of pull requests and of releases use the
`refreshed` view modifier: `PagedStore.refresh` reads the page on screen again without the loading state,
when the window becomes active and every 60 seconds while it is (`Polling.listInterval`; the queues go
through search, which allows 30 requests a minute).

The menu bar reaches the window through `AppCommands` (in the app target): "Quick Open..." and "Back" set
a value there and `RootView` watches it. Shortcuts that belong to one screen (reload, tabs, open on GitHub)
are on that screen's own controls. `QuickOpen` parses a pull request reference and filters the known
repositories; the debounce of the search is the cancellation of the `task(id:)` that calls the store.

`DiffParser` turns a patch into `DiffLine`s with numbers on both sides; `DiffLine.anchor` is the line and
side GitHub wants for a comment. `ReviewRules.problem` says why a review cannot be sent. A pending review is
kept in memory in `ReviewStore`, not on GitHub, so a half-written review is never visible to anyone and
needs no cleanup.

Every write goes through a `ChangeSender`: one change at a time per store, and a refusal is kept in `error`
for the screen. `ReviewStore`, `PullRequestStore` and `NewPullRequestStore` each own one. After a change the
store reloads what GitHub holds instead of patching its own copy. `PullRequestRules` and `ReviewRules` say
why a form cannot be sent yet.

Blame comes from the GraphQL `blame` field as ranges of lines; `BlameLayout.rows` joins them with the text
already on screen. File history is `repos/{repo}/commits` with a `path`, shown through `PagedStore` like
every other list.

The diff is drawn in SwiftUI (`DiffView`, a lazy stack of rows), not in the AppKit code view, because threads
and the comment field sit between lines. `ChangedFilesView` (file list plus `DiffView`)
serves both a pull request, with a `ReviewStore`, and a commit, without one and therefore read-only.
Blame is drawn the same way (`BlameView`). `CodeLineHighlighter` colors such
line-by-line code: it highlights the lines as one text, and `CodeColors.byLine` in the core (shared with the
iPhone app) cuts the result back into lines.

The detail side is one `NavigationStack` owned by `RootView`. `Route` names what can be pushed (a repository,
a pull request, a commit, a check, a release); lists only emit `NavigationLink(value:)`. A form that made
something which should open (a new pull request, a new release) pushes it with the `openRoute` action of
the environment, which appends to the same path. No screen is shown with `navigationDestination(item:)`:
such a screen is not in the path, and it is rebuilt as soon as a link on it pushes another one.

`MarkdownText` is the one view that shows Markdown, and the only one that knows the renderer: MarkdownUI
with its GitHub theme. MarkdownUI uses `@State`, so it builds only with Xcode installed and selected
(see CLAUDE.md). The renderer shows HTML as text, so `MarkdownText` first asks `MarkdownContent`
(RevueCore, pure, tested) for the text as blocks: Markdown with the HTML that has a plain form turned into
it, and the `<details>` sections, which the view folds.

The threads on lines belong to `ReviewStore`, which the pull request screen loads together with the
conversation. A thread knows the review that started it (`reviewID`), and the conversation shows it under
that review with the same `ThreadView` the diff uses. `PullRequestStore` is told which reviews started a
thread (`reviewsWithThreads`) and builds the conversation again from what it already loaded, because a
review without a summary is in it only then.

`Loadable` is the shared idle, loading, loaded, failed state. `ErrorText` (in the core, shared with the iPhone app) is the one place that
turns an error into text for the user.

## Storage

| What | Where |
| --- | --- |
| Tokens | Keychain, generic password, service `com.shumer.Revue.token`, one item per account id |
| Accounts and the selected one | `~/Library/Application Support/Revue/accounts.json` |
| Starred repositories and the last owner, per account | `~/Library/Application Support/Revue/preferences.json` |
| Theme, code font, notifications and update check | `~/Library/Application Support/Revue/settings.json` |
| Review requests already announced, per account | `~/Library/Application Support/Revue/review-requests.json` |
| Local clone of each repository, for "Review with Claude" | `~/Library/Application Support/Revue/review-folders.json` |
| Link of the review agent's session of each repository | `~/Library/Application Support/Revue/review-agents.json` |
| Worktrees of pull requests under review | `~/Library/Application Support/Revue/reviews/{owner}/{name}/pr-{number}` |

The Mac asks nothing of the Keychain about when a token can be read (`KeychainTokenVault.Accessibility.systemDefault`).
The iPhone app saves its tokens with `.afterFirstUnlockThisDeviceOnly`: they stay on the phone they were typed
on, out of backups that move to another device, and can be read by a refresh in the background.

JSON files go through `JSONArchive`. Besides them only those worktrees are written to disk, by git, and no
file ever contains a token.

## Background work

`AppModel` (app) owns the stores that live as long as the app and starts two loops once, however many
windows there are.

- **Review requests.** `ReviewRequestWatcher` (core) reads the first page of the review queue of every
  account through the same `PullRequestQuery` the sidebar queue uses, compares it with what it saw last
  time and returns what is new. `ReviewRequests` decides the wording and how many banners there are.
  `ReviewRequestNotifier` (app) is the only code that talks to `UserNotifications`; a click sets a target
  that `RootView` shows. The watcher also keeps how many pull requests wait per account (`waiting`), which
  the sidebar shows as a badge, so the queue is read every 5 minutes whether or not banners are turned on;
  the setting only decides whether the news is posted.
- **Updates.** `UpdateStore` (core) asks `GitHubClient.latestRelease` with an anonymous client (the
  repository is public, and a token would tie the check to an account) and keeps the state the settings
  and the sidebar show. `UpdateCheck` (core) holds every decision: which release counts, whether the
  unpacked bundle is this app at the promised version, whether its signature matches the running copy
  (`CodeIdentity`), where it goes and how the app comes back. `Updater` (app) only does: download, `ditto`,
  Trash, move, relaunch. Sparkle was not used: it wants its framework and XPC services embedded by hand
  without Xcode, and one zip per release needs none of what it adds.

## Settings

`SettingsStore` (core) keeps `AppSettings` and writes every change. The theme is applied through
`NSApp.appearance`. `CodeFont` (app) is the one place that turns the settings into a font; the code view,
the diff rows and the blame rows all take it from there.

## Code view

`CodeTextView` wraps an `NSTextView` (TextKit 1, no wrapping) with a separate `LineNumberGutter` view beside
it. The gutter is deliberately not an `NSRulerView`: a ruler lives inside the scroll view's content insets
and pushes the first columns of text under itself.

Highlighting: `CodeLanguage` (core) maps a path to a highlight.js language. `SyntaxHighlighter` is an
actor around Highlightr; it returns plain color runs, which the view applies to the text storage. It lives
with `CodeLineHighlighter` in the `CodeHighlight` library, which the iPhone app uses as well. The text
shows immediately and the colors arrive when ready.

## Build

No Xcode project. `scripts/build.sh` runs `swift build -c release`, assembles `build/Revue.app` by hand
(binary, `Info.plist`, resource bundles of dependencies into `Contents/Resources`) and signs it.

The version is written once, in `VERSION`; `build.sh` stamps it into the bundle with the commit count as
the build number. The icon is drawn by `scripts/make-icon.swift` into `Resources/AppIcon/Revue.iconset`,
which is kept in the repository and turned into an icns by `build.sh`.

Releases are built on GitHub Actions (`.github/workflows/release.yml`), on the `xcode-27` image, which
runs macOS 27. Publishing a release starts it: it checks that the tag is `v<VERSION>`, runs the tests,
imports the Developer ID certificate into a throwaway keychain, builds with `build.sh`, has Apple notarise
the app, staples the ticket and attaches `Revue-<version>-<build>-macos.zip` (made with `ditto`) to the
release. There is no ad-hoc fallback: without the signing secrets the run fails, because an unsigned build
cannot replace a signed copy. Until the build is attached the release carries nothing to install, so
installed copies do not offer it. Run by hand, the workflow is a dry run that keeps the build as an
artifact.

`scripts/release.sh` only publishes: it checks that the tree is clean, pushed and not yet tagged, and
creates the release `v<VERSION>` for the pushed commit, with `docs/releases/v<VERSION>.md` as its notes
(it refuses to run without that file). Once the build is attached the workflow appends the "Installing"
section, printed by `scripts/install-notes.sh` with the name of the attached file.

The repository secrets it needs: `DEVELOPER_ID_P12` (the certificate with its key, base64),
`DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY_P8` (the App Store Connect API key, base64), `NOTARY_KEY_ID` and
`NOTARY_ISSUER_ID`.

Dependencies, pinned exactly: Highlightr (MIT; `shumer/Highlightr` at a fixed revision, see below) and MarkdownUI 2.4.1 (MIT, in maintenance mode: its
author continues the work in Textual, which is the place to look if it ever stops building).

Highlightr is taken from our fork, `shumer/Highlightr`, branch `stable-theme-rules`: release 2.3.0 with one
fix. The original read a theme rule such as `.hljs-meta .hljs-string` as a rule for both classes and kept the
rules in a dictionary, so the color of `.hljs-meta` (the `<?php` of PHP, a preprocessor line) depended on the
order the dictionary was walked in, which changes from launch to launch. The fork reads the rules in the
order of the file, one selector at a time. `SyntaxHighlighterTests` hold the colors. The fix is offered to
`raspu/Highlightr`; when it is released there, the dependency goes back to the original.
