#!/bin/zsh
# Publish the pushed commit as the GitHub release v<VERSION>.
# What is in the release is read from docs/releases/v<VERSION>.md; how to install it is added by the workflow.
# Publishing is all this does: the Release workflow then tests, builds, signs, notarises and attaches
# the build, and installed copies offer it as an update once it is attached.
set -euo pipefail
cd "${0:A:h:h}"
repository="shumer/Revue"
fail() { print -u2 -- "$1"; exit 1 }

version="$(tr -d '[:space:]' < VERSION)"
tag="v$version"
[[ -z "$(git status --porcelain)" ]] || fail "Commit the changes first: a release is built from a commit."
git fetch --quiet --tags origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "Push main first: the tag must point at a pushed commit."
[[ -z "$(git tag --list "$tag")" ]] || fail "$tag exists already. Raise the number in VERSION."
notes="docs/releases/$tag.md"
[[ -s "$notes" ]] || fail "Write what is in this release into $notes first, and commit it."
[[ "$(gh api user --jq .login)" == "shumer" ]] || fail "gh is not on the personal account. Run: gh auth switch --hostname github.com --user shumer"

gh release create "$tag" -R "$repository" --target "$(git rev-parse HEAD)" --title "Revue $version" --notes-file "$notes"
print "Published $tag. The build is attached by the Release workflow: gh run watch -R $repository"
