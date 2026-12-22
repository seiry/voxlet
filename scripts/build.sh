#!/bin/zsh
# Builds dist/Voxlet.app from the SwiftPM target and signs it with the Apple Development certificate (or the one whose
# SHA-1 is in $SIGN_IDENTITY; "-" for ad hoc).
set -euo pipefail

root=${0:A:h:h}
cd "$root"
config=${CONFIG:-release}

swift build -c "$config"
bin_dir=$(swift build -c "$config" --show-bin-path)

app="$root/dist/Voxlet.app"
/bin/rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/Voxlet" "$app/Contents/MacOS/Voxlet"
cp Resources/Info.plist "$app/Contents/Info.plist"

# Date versions from the commit being built (local time), so rebuilding a commit gives the same version:
# 2026.11.29 to show, 20261129.1530 as the build number, and the short hash, marked -dirty for local edits.
if commit=$(git rev-parse --short HEAD 2>/dev/null); then
  version=$(git log -1 --format=%cd --date=format-local:%Y.%m.%d)
  build=$(git log -1 --format=%cd --date=format-local:%Y%m%d.%H%M)
  [[ -z $(git status --porcelain) ]] || commit="$commit-dirty"
else
  version=$(date +%Y.%m.%d)
  build=$(date +%Y%m%d.%H%M)
  commit=unknown
fi
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" "$plist"
/usr/libexec/PlistBuddy -c "Add :VoxletCommit string $commit" "$plist"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

# Signed by the team, the keychain and privacy grants recognise the app by team rather than by build, so rebuilds do
# not ask again. The requirement names the team instead of the certificate, so a renewed certificate still matches.
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development: / { print $2; exit }')}
sign_args=()
if [[ -n $identity && $identity != - ]]; then
  team=$(security find-certificate -a -Z -p | awk -v id="$identity" '/^SHA-1 hash:/ { hit = ($3 == id) } hit && !/^SHA-/' \
    | openssl x509 -noout -subject -nameopt multiline | awk '/organizationalUnitName/ { print $3; exit }')
  sign_args=(-r="designated => identifier \"dev.seiry.voxlet\" and anchor apple generic and certificate leaf[subject.OU] = \"$team\"")
else
  echo "warning: no valid Apple Development certificate; ad hoc signing loses keychain and privacy grants on every build" >&2
fi

# No hardened runtime: it would need an audio-input entitlement and buys nothing for a local build.
codesign --force --timestamp=none --sign "${identity:--}" "${sign_args[@]}" --identifier dev.seiry.voxlet "$app"
codesign --verify --verbose=1 "$app"
codesign -dr - "$app" 2>/dev/null | grep designated
echo "Built $app"
