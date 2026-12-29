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

- **Work**: "Waiting for review" (open pull requests where your review is requested) and "My pull requests"
  (open ones you opened), across all repositories, paged. Both come from GitHub
  search, so a classic token that is not authorized for an organization silently misses that organization.
  "Waiting for review" shows how many are waiting, from the look the app takes at the queue every 5
  minutes ("30+" when the queue is longer than one page).
  The rows stand under the name of their repository, repositories by name and the newest number first, so
  nothing moves when labels change in bulk. The heading counts its pull requests while the list fits one
  page. A longer list is still cut into pages by GitHub, most recently updated first, so a repository can
  have rows on two pages. A list that fits one page shows no pager.
  A row starts with the number and the title, and shows on the right a verdict of the review (not "Review
  required", which is the usual case), comments and open threads, the first three labels in their colours
  and when it last changed. In "My pull requests" it is one line that starts with the state as an icon,
  green for open and grey for a draft. In "Waiting for review" it has the avatar and the name of the
  author, and a draft says so.
- **Starred**: repositories marked with the star. Kept in the app per account, not on GitHub, so starring
  here does not change your GitHub stars.
- **Repositories**: an owner picker (you or one of your organizations) and the ten repositories of that
  owner with the most recent pushes. The owner is remembered per account. A private repository has a
  small lock after its name.
- **All repositories**: opens the full list for an owner.

An account can see thousands of repositories, so the full list is never loaded into the sidebar.

## Quick open

Command-K, or "Quick Open..." in the Go menu.

- Before anything is typed it lists the starred and the recent repositories.
- A few letters filter them at once and, a moment later, add what GitHub finds by name in your account and
  your organizations (the owner shown in the sidebar first). Several words must all be in "owner/name".
- "#12" is pull request 12 of the repository on screen, "owner/name#12" is one of any repository, and the
  address of a pull request page on GitHub is taken as well.
- Up and Down choose, Return opens, Escape closes. If the search on GitHub fails, the panel says so and
  keeps what it already had.

## Keyboard

| Keys | Does |
| --- | --- |
| Command-K | Quick open |
| Command-[ | Back |
| Command-R | Reload what is on screen: a queue, a repository, a list of repositories, a pull request, a commit or a check |
| Command-Return | Send what is being written: a line comment, a reply, a review, a new pull request |
| Escape | Leave a line comment or a reply without sending it |
| Command-1, 2, 3 | The tabs of a repository (Code, Commits, Pull requests) and of a pull request (Conversation, Commits, Files changed) |
| Shift-Command-O | Open what is on screen on GitHub |
| Command-F | Find in the file or the log on screen |
| Command-, | Settings |

A click on the sidebar item that is already selected goes back to its first screen, from however deep a
pull request or commit was opened. For a repository that is the Code tab with the file list.

## All repositories

- The repositories of one owner, most recently pushed first, 30 per page, with a pager at the bottom.
- Search by name runs on GitHub (`in:name`, forks included), so it covers every repository of the owner.
  GitHub search returns at most the first 1000 matches.
- The owner can be switched in the toolbar without leaving the screen; it is the same choice as the owner
  picker of the sidebar, which follows.
- Each row has a star button. Opening a repository pushes it onto the screen, with Back to return.

## Repository

Four tabs: Code, Commits, Pull requests, Releases.

- **Code**: the file tree of the selected branch and a read-only viewer. The README opens by default.
  - **Filter files** above the tree: type a part of a name and the tree becomes a flat list of the files
    whose path contains every word typed, those whose name matches first (the first 200). Nothing is asked
    of GitHub for it.
  - The open file has three views: Source, Blame and History.
  - Text files are shown with line numbers and syntax highlighting (highlight.js through Highlightr, light
    and dark themes). Files over 300 000 characters are shown without colors.
  - Images are shown as images. Binary files and files over 1 MB are not downloaded; a link opens them on
    GitHub.
  - Cmd+F searches inside the open file.
  - **Blame** (text files): every line with the commit that last changed it: month, year and author,
    written once per run of lines from the same commit, with the title of the commit on hover. A click
    opens the commit. Lines wrap here instead of scrolling sideways.
  - **History**: the commits that changed the open file on the selected branch, newest first, paged.
    Works for any file, also images and binaries.
  - Very large repositories come back from GitHub truncated; the tree says so.
- **Commits**: the history of the selected branch, newest first, 30 per page, with the same pager as the
  history of a file.
- **Pull requests**: the pull requests of the repository, Open, Closed or All, most recently updated first,
  paged. A row shows the status (open, draft, merged, closed), number, author, up to three labels and the
  last update. Next to the title is a mark for the checks of the last commit (passed, failed, running;
  nothing when the commit has none), and after the author where the review stands: approved, changes
  requested or review required, then how many comments it has and, in orange, how many threads on lines
  are not resolved (counted among its first 100 threads). The marks of a whole page come in one extra request; when it fails the
  list shows without them. The two queues in the sidebar show the same.
  These lists, and the list of releases, keep themselves current: the page on screen is read again when
  the window comes to the front and every minute while it stays there, and the rows change in place
  without dimming. A window in the background asks GitHub for nothing. A read that fails this way leaves
  the list as it is.
  - **New pull request...**: where the changes come from and where they go, each a repository and a branch,
    then a title, a description and "Create as draft". The repositories offered are the original, the
    repository on screen when it is a fork, and your own fork of it. Opened from a fork, or when you have a
    fork, the form starts as "fork into original", with the original's default branch as the target; both
    sides can be changed. Without any fork both branches are in the same repository. A branch is chosen
    in the branch picker, which searches every branch of the repository. The new pull request opens as soon as GitHub created it. Forks that
    belong to an organization or were renamed are not found; open the fork itself in that case.
- **Releases**: the releases of the repository, newest first, 30 per page. A row shows the title, the tag,
  the author, how many files are attached and when it was published, with a badge for a draft, a
  pre-release and the one GitHub calls the latest. Next to the title is a mark for the workflows the release
  started (passed, failed, running), for the releases behind the newest hundred such runs; nothing when it
  started none. Drafts are listed for a token that may write.
  - **A release** opens with its description (rendered Markdown), tag, branch, author and files. Above the
    description are the jobs of the workflows that publishing it started, the same block as the checks of a
    pull request: the verdict, the list on a click, and a job opens with its steps and log. Only runs the
    release itself started are shown, not the other checks of that commit, and running jobs are read again
    every few seconds. A file is
    saved to the Mac with the button on its row; it is fetched through the API, so files of a private
    repository work. **Attach file...** adds a file, **Edit...** changes the title, the description and the
    two marks, **Publish release** makes a draft public, **Delete release...** removes the release and its
    files and leaves the tag. Publishing and deleting ask first.
  - **New release...**: a tag (typed, or picked from the newest 100 the repository has), the branch a new
    tag is made from (the branch picker, with search), a title, a description, "Pre-release" and "Save as draft". **Generate release notes**
    asks GitHub for the description it writes from the pull requests merged since the previous release, or
    since a tag you pick, and puts it into the form to be edited. The form says whether the tag is new. The
    button names what it does (Publish release, Save draft); publishing asks first, because it notifies the
    watchers and starts the workflows that run on a release. If GitHub refuses, its reason is shown and the
    form keeps the text. Changing the tag of an existing release and removing a single file are not built.
- **Branch picker**: the same control in the toolbar, in the new pull request and in the new release. It
  opens a list of the first 50 branches with a search field; typing asks GitHub for the branches whose name
  contains the text, anywhere in the name, so a branch is found in a repository with thousands of them.
- **Toolbar**: star, branch picker, reload, open the current file or repository on
  GitHub.

## Commit

Opens from any commit row (branch history, file history, pull request commits) and from blame, with Back to
return.

- The title and the rest of the message, author, when it was made (the exact time on hover), full sha, added and removed lines, and a note when it
  is a merge commit.
- The changed files and the unified diff of the selected one, the same view as in a pull request but
  read-only: a commit takes no comments here. GitHub sends the first 300 files of a commit.
- Toolbar: reload, open on GitHub.

## Pull request

Opens from any pull request list and takes the whole right side, with Back to return.

- **Header**: title, status, author, source and target branch, how the checks stand ("1 failed, 1
  passed"; a click goes to the checks card), added and removed lines, changed files, all in one line from the left. For an
  open pull request the reviewers are under it, on the Conversation tab only; on Commits and Files changed
  the header is two lines, so the diff gets the room.
- **Conversation**: laid out like the pull request page on GitHub. The description first (without a
  first heading that only repeats the title), then comments,
  submitted reviews, pushed commits and events in the order they happened; commits with nothing between
  them are one block, and each opens its commit. Approvals and change requests are marked.
  Under a review are the threads it started on lines, as on GitHub: the file and the line, the last four
  lines of the code the comment was written on, the comments, **Reply...** and **Resolve thread** or
  **Unresolve thread**. A resolved thread is folded into one line ("Resolved", who started it, how many
  comments) with **Show**; one whose code has changed since is marked "Outdated". A review without a
  summary is shown when it started a thread, and left out when it is only a reply in one.
  When some threads are not resolved, a line above the description says how many, and **Show the first**
  scrolls to the first of them. If the threads cannot be loaded, the conversation says so and offers to
  try again; the rest of it stays.
  The text is laid out in a column up to 860 points wide, however wide the window is.
  Events are one line each, and several of one kind that one person made within a minute are one line
  ("requested a review from a, b and c"): a review requested or taken back, a label added or removed, a force push, a
  new title, an assignment, draft and ready for review, closed, reopened, merged, the branch deleted or
  restored, the base branch changed, a review dismissed. Other kinds of events are left out.
  The whole conversation is loaded, up to 500 comments, 500 reviews, 500 events and the 250 commits GitHub
  lists; a longer one says at its end that the rest is on GitHub.
- **Add a comment**, at the end of the conversation: a comment on the pull request as a whole, not tied to
  a line. It is sent at once with the **Comment** button or Command-Return and appears in the conversation;
  everyone subscribed to the pull request is notified. If GitHub refuses, its reason is shown and the text
  stays in the field.
- **Edit** and **Delete...** stand on the comments you wrote, also on lines and in replies, here and on Files
  changed. Edit turns the text into a field with **Save** and **Cancel**; an empty text cannot be saved, and if
  GitHub refuses, its reason is shown and the text stays in the field. Delete asks first and cannot be undone.
  The summary of your own review can be edited too, but not deleted: GitHub keeps a submitted review, and
  editing it leaves its verdict as it is. The description has **Edit** when you opened the pull request.
  Texts of other people have no buttons, also where GitHub would let you change them.
- **Mentions**: typing "@" in a comment field (the conversation, a comment on a line, a reply) lists the
  people it can name right under the "@", and the page scrolls so the whole list is in view: the author, the reviewers and everyone who wrote in the conversation
  first, then the first 100 people of the repository, without the account that is writing. Typing narrows the list by login. Up and Down choose,
  Return, Tab or a click puts the login in, Escape closes the list. Any other login can still be typed by
  hand.
- **Wide window**: when the pull request has about 1220 points of width, a side column of 300 points stands
  to the right of the conversation behind a rule, always in view, and the header and the conversation
  together sit in the middle of the window. The column has three sections, not cards: **Reviewers** (one
  row per person with the verdict or a clock at the right edge, and a plus in the heading to ask someone),
  **Checks**, and merging (the full-width **Merge...** with **Close pull request** and **Convert to draft**
  under it). The header then has no reviewers row and no checks chip. In a narrower window they are where
  the items below say.
- **Checks**, under the conversation: a card for the checks of the latest commit (GitHub Actions jobs,
  checks of other apps and commit statuses). A run that was run again, by "Re-run" or by reopening the
  pull request, is left out: only the newest run of a job counts, as on GitHub. Its head says the verdict, "Some checks failed" or "All checks
  passed", and how many ended how, "1 failed, 2 running, 5 passed"; a click on it shows or hides the list,
  which is open by itself when something failed or is still running. Each row has the result, the app
  that ran it and how long it took, and the whole row opens the check inside the app (see
  Check below); a commit status, which is only a link, opens in the browser. While
  a check is running, the list is fetched again every 15 seconds for as long as the pull request is on
  screen, and when the last one finishes the pull request itself is fetched again, because whether it can
  be merged depends on them. A
  token that may not read checks gets a message in this block and the rest of the page as usual. The first
  100 checks are listed.
- **Merge card**, under the checks: whether the pull request can be merged, as a verdict in a few words
  with the reason under it (conflicts, blocked by a required review or check, behind the base branch,
  failing checks, or still being computed by GitHub),
  and right under that **Merge...**, **Close pull request** and **Convert to draft** (**Ready for review**
  on a draft). These buttons have a border and an icon, darken under the pointer, which turns into a hand,
  and fade when they cannot be used; the tooltip of a faded one says why. Merge is filled green when GitHub
  reports the pull request as ready. A closed pull request has **Reopen pull
  request** there, a merged one **Delete branch**. See Actions below.
- **Commits**: the commits of the pull request (up to the 250 GitHub lists).
- **Files changed**: the list of changed files (added and removed lines, unresolved threads) and the unified
  diff of the selected one, with line numbers on both sides and syntax highlighting. In the list the name
  of a file is shown whole and its folder gives way. A long line wraps under its own code, keeping its
  indentation. A file GitHub sends
  no diff for (binary, only renamed, too large) says so. The first 1000 files are loaded.
- **Toolbar**: on Files changed, **Finish review...** with the number of pending comments; reload, **Review
  with Claude**, open on GitHub.

### Review with Claude

Hands the pull request to the Claude app for a review with the whole code at hand. The button is a menu with
two ways to do it.

**Ask my agent** is for a Claude session you already have for the repository:

- The first time for a repository it asks which session that is and remembers it. The sessions of the Claude
  app on this Mac are listed with their title and folder, the latest first, with a search over both; archived
  ones and runs of a schedule are left out. A click chooses the session and opens it.
- The link of a session (`claude://claude.ai/epitaxy/...`) can be pasted instead, also when the list cannot be
  read. Any other text is refused.
- It copies a review request and opens the session. Pasting (⌘V) and sending are yours: the Claude app takes
  no text for an existing session from a link. The request replaces what was on the clipboard.
- The request names the pull request with its number, title, branches, author and address, and asks to read the
  description and its ticket, follow `AGENTS.md` and `CLAUDE.md`, and report there without changing or
  posting anything. No clone and no worktree is involved.

**New session in a worktree** starts from nothing:

- The first time for a repository the button asks for your local clone of it, or of your fork of it, and
  remembers the folder. A clone of the repository is one with a remote that points at it. A clone of a fork
  is one whose `origin` has the same repository name under another owner; the pull request is then fetched
  from the repository's address on the same host, so an SSH host alias keeps working. Any other folder is
  refused; a fork under another name needs the repository added to the clone as a remote.
- Then git fetches the pull request and its base branch into that clone and adds a worktree at the head
  commit under `~/Library/Application Support/Revue/reviews/{owner}/{name}/pr-{number}`. Your clone's files
  and current branch are not touched; it only gains the fetched commits and the worktree entry. A later
  click moves the same worktree to the newest commit. Git runs with your own setup (SSH keys, host aliases);
  the token of the account is not used.
- Claude opens with a new Code session in that worktree and the request typed in: read `AGENTS.md` and
  `CLAUDE.md` first, then the description, then the diff against the base and the code around it, and
  report findings with file and line without changing or posting anything. The description is passed as
  the author's text, up to 6000 characters. Claude asks to confirm the folder, and sending the request is
  your click.
- The worktree is removed when the pull request is opened here again after it was merged or closed, and by
  "Forget" in Settings.

### Review

- Hover a line of the diff and press the comment button, in the column of the plus and minus marks, to
  write a comment on it. The comment is kept as
  **pending**: nothing is sent yet, and it can be deleted. Pending comments live only while the pull request
  is open on screen; leaving the pull request or quitting drops them.
- **Finish review...** in the toolbar opens the last step: a summary, the verdict (Comment, Approve,
  Request changes) and a button named after the verdict (**Send comments**, **Approve**, **Request
  changes**), which sends the summary and every pending comment in one request. Request changes
  needs a summary; Comment needs a summary or at least one pending comment. If GitHub refuses (for example
  approving your own pull request), its reason is shown and nothing is lost.
- Existing threads are shown under their line (and under their review in the conversation). A thread can
  be replied to (sent at once) and resolved or reopened. Resolved threads start folded. Threads whose line is no longer in the diff are listed under the
  file.
- A comment can be attached to one line. Multi-line comments and suggestions are not built.

### Actions

Merging, closing, reopening and deleting the branch are in the merge card under the checks; the reviewers
are under the header. Every button names what it does, and GitHub's reason is shown when it refuses.

- **Merge...** (open pull requests): choose among the methods the repository allows (merge commit, squash,
  rebase) and confirm with a button that names the method. The merge is sent for the commit that is on
  screen; if the branch moved since, GitHub refuses and the pull request has to be reloaded. Disabled for
  drafts and when GitHub reports conflicts. When rules block the merge (a required review or check is
  missing) and the pull request is not a draft, the button reads **Merge anyway...**: GitHub refuses unless the account may bypass the rules. The button is filled only when GitHub reports the pull
  request as ready to merge. The commit message is GitHub's default.
- **Close pull request**, with a confirmation, and **Reopen pull request** for a closed one.
- **Convert to draft** on an open pull request and **Ready for review** on a draft.
- **Delete branch**, with a confirmation, on a merged pull request whose branch lives in the same repository
  and when the repository does not delete merged branches itself.
- **Reviewers**: first everyone who approved or requested changes, with a check or a cross (the last
  verdict of each person; a dismissed review does not count), then the people whose review is still
  requested, with a clock. A click on a requested person offers to take the request back. And
  **Request review...**, a list of the first 100 people who can be assigned, with a filter; a login that is
  not in the list can be typed. Requesting notifies the person. Teams are not supported.
- **Copilot**, first among the reviewers, where the repository has Copilot code review. A click opens a
  menu that asks it for a review at one of the efforts the repository allows (Lite, Balanced, Max,
  Adaptive; the one a review gets by default is marked). GitHub offers no choice of a model. Asking sends
  the request at once and spends the Copilot quota. While the review is awaited Copilot has a clock and
  cannot be asked again. The request shows in the conversation at once, and while the review is awaited
  the screen looks every 15 seconds whether it came: then the review and its threads appear and the clock goes. **Show
  its last review** in the same menu scrolls the conversation to it. A refusal is shown with its reason
  (no quota left, not installed, already asked). After GitHub says the repository gets no Copilot reviews,
  Copilot is not offered in that repository until the app is started again. If where Copilot stands
  cannot be read, the side column says so and the rest of the screen stays.
- **Details**, under the merge section of the side column; in a narrower window a folded "Details" card
  under the merge card. As on the page of the pull request on GitHub, and every change is sent at once:
  - **Assignees**: who is assigned; "assign yourself" when nobody is; the gear lists the people who can
    be assigned, with a filter, and a login that is not in the list can be typed. A click on an assigned
    person offers to remove them.
  - **Labels**: the labels with their colours; the gear lists the first 100 labels of the repository
    with a filter, and a click sets or clears one while the list stays open.
  - **Projects**: the projects the pull request is in, shown only. A classic token reads them only with
    the `read:project` scope; without it the block says so.
  - **Milestone**: the milestone; the gear lists the first 100 open milestones, and "No milestone".
  - **Development**: the issues that merging closes, shown only. One opens on GitHub, because issues are
    not part of this app. Linking an issue is not built.
  - **Notifications**: **Subscribe** or **Unsubscribe**. Custom notification settings are not built.
  - **Participants**: everyone who took part, as avatars with the login on hover.
  - **Lock conversation...** (asks first) and **Unlock conversation**; for a pull request from a fork,
    whether maintainers may edit it, which its author can switch.
  When the details cannot be read, the block says so and offers to try again; the rest of the screen stays.
- Editing the title is not built.

Descriptions, comments and reviews are rendered as Markdown in the GitHub style: headings, lists, task
lists, tables, quotes, code blocks, links and images. GitHub also lets HTML into Markdown, and bots write
with it, so what has a plain form is turned into it first: a `<details>` section folds and unfolds under
its summary (open when it says `open`), a `<picture>` is replaced by its caption, an `<img>` and an `<a>`
become a Markdown image and link, bold, italic, code, line breaks and paragraphs become their Markdown,
`<sub>` and `<sup>` lose their tags, and comments (`<!-- -->`) are dropped. Code is left as written. Other
HTML (a table written in tags, for example) is still shown as text.

## Check

Opened with "Details" from the checks of a pull request.

- **Header**: the name, how it ended, the app that ran it, how long it took and when it started.
- **A GitHub Actions job**: on the left the errors the job marked in its log, the annotations (a message
  with its file and line) and the steps, each with its result and duration; on the right the whole log,
  without the timestamps and the terminal color codes, in the code font, with search. The log is folded
  into the groups the runner made of it: a click on the heading of a group unfolds or folds it, and the
  groups with an error start unfolded. Errors have a red tint and warnings a yellow one, a command starts
  with "$". A log with an error opens on the first one, and a click on an error in the list on the left
  leads to it in the log. Text is selected across lines as before. Of a log longer than about two million characters
  only the end is shown. GitHub keeps logs for a limited time; after that the steps are still there and the
  log says that it is gone.
- **A check of another app**: the title and summary it reported, rendered as Markdown, and its annotations.
- **A running job** has no log yet, GitHub gives it out when the job finishes. Its steps are fetched again
  every 15 seconds while the screen is open, and the log loads when it is done.
- **Re-run job**, for a finished GitHub Actions job: starts it again on GitHub, with the jobs that depend
  on it, and moves the screen to the new attempt. If GitHub does not list the new attempt yet, the screen
  says so and it is opened from the pull request.
- **Cancel run...**, for a running one: stops the whole workflow run, every job of it, after a
  confirmation. Both need a token that may write to Actions (classic: `repo`; fine-grained: Actions, read
  and write); without it GitHub refuses and the app shows its answer.
- **Toolbar**: reload, open on GitHub.

## Settings

The settings open from "Settings" at the bottom of the sidebar, from the account menu, or with Revue,
Settings... (Command+comma). There are two tabs: General and Accounts.

- **Theme**: System, Light or Dark, for every window.
- **Code font**: the family and the size (9 to 24 points) used for files, diffs and blame. The list holds
  the fixed-pitch fonts installed on the Mac; the default is the system monospaced font at 12 points.
- **Notifications**: a system notification when a pull request starts waiting for your review. Every
  account is checked every 5 minutes while Revue is running, and what was already seen is remembered
  between launches, so a request that arrived while the app was closed is announced at the next start.
  Requests already waiting when an account is first checked are not announced. Up to three new requests
  get a notification each, more get one for all of them. A click opens the pull request (or the review
  queue), switching the account when needed. Only the first page of each queue is watched.
- **Review with Claude**: the local clones chosen so far. "Forget" removes the choice and the review
  copies made from that clone. The sessions chosen for **Ask my agent** are listed below them by name; "Forget" makes
  the button ask again.
- **Updates**: see below.

## Updates

Revue updates itself from the releases of `shumer/Revue`.

- It looks for a newer release 30 seconds after launch and every six hours, unless "Check for updates
  automatically" is off. Revue, Check for Updates... and "Check now" in the settings look at once.
- A newer release shows as "Version X is available" at the bottom of the sidebar and in the settings.
  Nothing is downloaded or replaced until you click **Install and relaunch**.
- The download is unpacked and checked before anything is touched: it has to be Revue at the promised
  version, signed by the same developer as the running copy. The old copy goes to the Trash, the new one
  takes its place and the app relaunches. A copy that runs from a read-only place is installed into
  Applications instead.
- A copy started without an app bundle (`swift run`) does not check and cannot install.

## Not built yet

Not planned for version 1: issues, the GitHub notification inbox, starting a workflow that is not a re-run,
editing files, cloning repositories (a clone you already have is used by "Review with Claude" only), DevDeck integration (only the `revue://` URL scheme is registered).
