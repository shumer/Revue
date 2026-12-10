#!/bin/zsh
# Build the release binary and wrap it into build/Revue.app.
set -euo pipefail
cd "${0:A:h:h}"
team_id="MW9955TT6R"
./scripts/swift.sh build -c release
bin_path="$(./scripts/swift.sh build -c release --show-bin-path)"
app_path="$PWD/build/Revue.app"
rm -rf "$app_path"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$bin_path/Revue" "$app_path/Contents/MacOS/Revue"
cp Resources/Info.plist "$app_path/Contents/Info.plist"
# VERSION is the one place the version is written; the updater compares it with the release tag.
# The build number is the commit count, so a later commit is always a later build.
version="$(tr -d '[:space:]' < VERSION)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" \
  -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$app_path/Contents/Info.plist"
# The iconset is drawn by scripts/make-icon.swift and kept in the repository.
iconutil -c icns Resources/AppIcon/Revue.iconset -o "$app_path/Contents/Resources/Revue.icns"
# Resource bundles of dependencies are looked up in Contents/Resources at run time.
for bundle in "$bin_path"/*.bundle(N); do
  ditto "$bundle" "$app_path/Contents/Resources/${bundle:t}"
done
# A stable Developer ID signature keeps Keychain access from prompting after every rebuild.
if [[ -z "${CODE_SIGN_IDENTITY:-}" ]]; then
  CODE_SIGN_IDENTITY="$(security find-identity -v -p codesigning \
    | awk -v team="($team_id)" '/Developer ID Application/ && index($0, team) { print $2; exit }')"
fi
identity="${CODE_SIGN_IDENTITY:--}"
if [[ "$identity" == - ]]; then
  codesign --force --sign - --timestamp=none "$app_path"
else
  codesign --force --sign "$identity" --options runtime --timestamp "$app_path"
fi
codesign --verify --deep --strict "$app_path"
print "$app_path"
