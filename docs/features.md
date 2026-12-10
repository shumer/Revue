# Features

What Revue does today. Updated in the same commit as the feature it describes.

## Accounts

- Several GitHub accounts, each with its own personal access token (classic or fine-grained) and its own API
  address (Advanced, for hosts other than `api.github.com`).
- A token is checked before it is saved. The check shows the user, the kind of token, its scopes and expiry,
  and warns about missing scopes (`repo`, `read:org`) and about organizations that still need SSO
  authorization.
- Tokens are stored in the Keychain. Adding a second token for the same user and host replaces the first.
- The account switcher is at the top of the sidebar. Accounts are managed in Settings (Cmd+,).

## Sidebar

- **Work**: "Waiting for review" and "My pull requests". Placeholders until pull requests are built.
- **Starred**: repositories marked with the star. Kept in the app per account, not on GitHub, so starring
  here does not change your GitHub stars.
- **Repositories**: an owner picker (you or one of your organizations) and the ten repositories of that
  owner with the most recent pushes. The owner is remembered per account.
- **All repositories**: opens the full list for an owner.

An account can see thousands of repositories, so the full list is never loaded into the sidebar.

## All repositories

- The repositories of one owner, most recently pushed first, 30 per page, with a pager at the bottom.
- Search by name runs on GitHub (`in:name`, forks included), so it covers every repository of the owner.
  GitHub search returns at most the first 1000 matches.
- The owner can be switched in the toolbar without leaving the screen.
- Each row has a star button. Opening a repository pushes it onto the screen, with Back to return.

## Repository

Three tabs: Code, Commits, Pull requests (placeholder).

- **Code**: the file tree of the selected branch and a read-only viewer. The README opens by default.
  - Text files are shown with line numbers and syntax highlighting (highlight.js through Highlightr, light
    and dark themes). Files over 300 000 characters are shown without colors.
  - Images are shown as images. Binary files and files over 1 MB are not downloaded; a link opens them on
    GitHub.
  - Cmd+F searches inside the open file.
  - Very large repositories come back from GitHub truncated; the tree says so.
- **Commits**: the history of the selected branch, 50 at a time, each with a link to the commit on GitHub.
- **Toolbar**: star, branch picker (first 100 branches), open the current file or repository on GitHub.

## Not built yet

Planned for version 1: pull request lists, pull request details, unified diff with inline comments,
review (approve, request changes, comment), creating, closing and merging pull requests.

Not planned for version 1: issues, notifications, CI and Actions, editing files, local clones, rendered
Markdown, DevDeck integration (only the `revue://` URL scheme is registered).
