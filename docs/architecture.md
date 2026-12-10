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
`repos/{repo}/pulls/{number}/commits`, `repos/{repo}/pulls/{number}/files`, `repos/{repo}/commits/{sha}`.

Writes: `POST repos/{repo}/pulls/{number}/reviews` (verdict, summary and inline comments at once),
`POST repos/{repo}/pulls/{number}/comments/{id}/replies`, and the GraphQL mutations `resolveReviewThread`
and `unresolveReviewThread`. Threads are read with the GraphQL `reviewThreads` connection.
Pull request actions: `POST repos/{repo}/pulls`, `PATCH repos/{repo}/pulls/{number}` (state),
`PUT repos/{repo}/pulls/{number}/merge` (with the head `sha`), `DELETE repos/{repo}/git/refs/heads/{branch}`,
`POST` and `DELETE repos/{repo}/pulls/{number}/requested_reviewers`. Reads for them: `repos/{repo}` (allowed
merge methods, and the `parent` of a fork) and `repos/{repo}/assignees` (who can review). A pull request
from a fork is created in the original with `head` as "owner:branch"; `PullRequestRules` decides which
repositories are offered and builds that `head`.

Pull request lists come from two endpoints with different shapes (`pulls` and `search/issues`). Both are
mapped to `PullRequestSummary` inside the client, so stores and views know one row type.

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
| `NewPullRequestStore` | the form for a new pull request | `NewPullRequestSheet` |
| `RepositoryBrowser` | branch, file tree, open file, commits of one repository | `RepositoryView` |

Loads are guarded against stale answers: after every `await` a store checks that the account, owner, branch,
file or page it asked for is still the current one, and drops the answer otherwise.

Every paged screen uses `PagedStore` with the `PagedList` and `PagerView` views; a new list is a query type
and a loader, not a new store. `Timeline.merge` turns comments and reviews into one conversation.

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
line-by-line code: it highlights the lines as one text and cuts the result back into lines.

The detail side is one `NavigationStack` owned by `RootView`. `Route` names what can be pushed (a repository,
a pull request, a commit); lists only emit `NavigationLink(value:)`.

`MarkdownText` is the one view that shows Markdown. Today it shows the source as text. MarkdownUI was tried
and does not build with the macOS 27 SDK under Command Line Tools (it uses `@State`, see CLAUDE.md), so the
renderer waits for Xcode.

`Loadable` is the shared idle, loading, loaded, failed state. `ErrorText` (in the app) is the one place that
turns an error into text for the user.

## Storage

| What | Where |
| --- | --- |
| Tokens | Keychain, generic password, service `com.shumer.Revue.token`, one item per account id |
| Accounts and the selected one | `~/Library/Application Support/Revue/accounts.json` |
| Starred repositories and the last owner, per account | `~/Library/Application Support/Revue/preferences.json` |

JSON files go through `JSONArchive`. Nothing else is written to disk, and no file ever contains a token.

## Code view

`CodeTextView` wraps an `NSTextView` (TextKit 1, no wrapping) with a separate `LineNumberGutter` view beside
it. The gutter is deliberately not an `NSRulerView`: a ruler lives inside the scroll view's content insets
and pushes the first columns of text under itself.

Highlighting: `CodeLanguage` (core) maps a path to a highlight.js language. `SyntaxHighlighter` (app) is an
actor around Highlightr; it returns plain color runs, which the view applies to the text storage. The text
shows immediately and the colors arrive when ready.

## Build

No Xcode project. `scripts/build.sh` runs `swift build -c release`, assembles `build/Revue.app` by hand
(binary, `Info.plist`, resource bundles of dependencies into `Contents/Resources`) and signs it.

Dependencies: Highlightr 2.3.0 (MIT), pinned exactly.
