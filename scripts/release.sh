#!/bin/zsh
# Publish the pushed commit as a GitHub release: test, build, sign, zip and attach.
# Copies of the app that are already installed find the release and offer to install it.
#
# Releases are made on this machine and not on GitHub Actions for now: the hosted runners have no
# macOS 27 image, which the tests need, and the signing identity lives in this Keychain.
# The build is signed with the Developer ID but not notarised, so a copy downloaded with a browser
# is stopped by Gatekeeper; what the app downloads itself carries no quarantine and opens.
set -euo pipefail
cd "${0:A:h:h}"
repository="shumer/Revue"
team_id="MW9955TT6R"
fail() { print -u2 -- "$1"; exit 1 }

version="$(tr -d '[:space:]' < VERSION)"
tag="v$version"
[[ -z "$(git status --porcelain)" ]] || fail "Commit the changes first: a release is built from a commit."
git fetch --quiet --tags origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "Push main first: the tag must point at a pushed commit."
[[ -z "$(git tag --list "$tag")" ]] || fail "$tag exists already. Raise the number in VERSION."
[[ "$(gh api user --jq .login)" == "shumer" ]] || fail "gh is not on the personal account. Run: gh auth switch --hostname github.com --user shumer"

./scripts/test.sh
./scripts/build.sh
# An ad-hoc build cannot replace a signed copy: the updater refuses it, and the Keychain would ask again.
codesign -dv build/Revue.app 2>&1 | grep -q "TeamIdentifier=$team_id" || fail "The build is not signed with the Developer ID of team $team_id."

name="Revue-$version-$(git rev-list --count HEAD)-macos.zip"
# ditto rather than zip: it keeps the bundle's structure and attributes, which the signature covers.
ditto -c -k --keepParent build/Revue.app "build/$name"
gh release create "$tag" "build/$name" -R "$repository" --target "$(git rev-parse HEAD)" --title "Revue $version" --generate-notes
print "Published $tag with $name"
