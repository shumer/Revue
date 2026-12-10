#!/bin/zsh
# Print the "Installing" section of a release's notes for the given asset.
# The Release workflow appends it once the build is attached, because only then the file has a name.
set -euo pipefail
asset="${1:?usage: install-notes.sh <asset name>}"

cat <<NOTES

<!-- revue-install -->

---

## Installing

Needs macOS 27. Download \`$asset\` below, unzip it, drag \`Revue.app\` into Applications and open it. The build is signed with a Developer ID and notarised by Apple, so macOS opens it as it is.

Or in a terminal, once the download is in your Downloads folder:

\`\`\`
pkill -f "Revue.app/Contents/MacOS/Revue"; ditto -x -k ~/Downloads/$asset /Applications && open /Applications/Revue.app
\`\`\`

The first command quits a copy that is already running, which matters when this replaces an older one.

On the first start add an account in Settings with a personal access token; it is kept in the Keychain. From here on the app updates itself: it looks for a newer release and offers to install it.
NOTES
