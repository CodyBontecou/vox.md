#!/usr/bin/env bash
# Point this job at an exact Xcode version without sudo (self-hosted runners run
# as a standard user, so `xcode-select -s` is not available). Searches the
# /Applications/Xcode*.app bundles that GitHub images and the Mac mini use and
# exports DEVELOPER_DIR for the following steps.
#
# Pass one or more versions in order of preference (e.g. `27.3 27.2`): the first
# one installed wins. The Mac mini updates Xcode on its own, while hosted images
# lag behind, so a list keeps both working across an Xcode update.
set -euo pipefail
[ "$#" -gt 0 ] || { echo "usage: select-xcode.sh <version> [<fallback version>...], e.g. 27.3 27.2" >&2; exit 2; }
for want in "$@"; do
  for app in /Applications/Xcode_"$want".app /Applications/Xcode_"$want".0.app /Applications/Xcode*.app; do
    [ -d "$app/Contents/Developer" ] || continue
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null || true)
    [ "$version" = "$want" ] || [ "$version" = "$want.0" ] || continue
    echo "DEVELOPER_DIR=$app/Contents/Developer" >> "$GITHUB_ENV"
    DEVELOPER_DIR="$app/Contents/Developer" xcodebuild -version
    exit 0
  done
done
echo "::error::None of Xcode $* is installed on this runner (looked in /Applications/Xcode*.app)"
exit 1
