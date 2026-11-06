#!/bin/bash
#
#  install-mac.sh
#  SolaPraise
#
#  Builds the app for this Mac — the iPad app as it runs on Apple
#  silicon, "Designed for iPad" — in Release, and installs it as
#  ~/Applications/SolaPraise.app, quitting the copy that is running.
#
#  The app's data (sign-in, saved charts, corrections) lives with its
#  bundle id, not with the copy, so it carries over from one build to
#  the next.
#
#  WHY THE WRAPPER: an iPad app on the Mac is the iOS bundle inside an
#  .app of its own (Wrapper/, and WrappedBundle pointing into it), as the
#  App Store installs one. The iOS bundle copied on its own does not open
#  ("incorrect executable format").
#
#  macOS asks about the developer on a new build's first launch, and the
#  app shows no window until that is answered.
#
#  Run:
#      Tools/install-mac.sh
#

set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED="${TMPDIR:-/tmp}/solapraise-mac"
TARGET="$HOME/Applications/SolaPraise.app"

# This Mac as a destination for the iPad app.
MAC_ID=$(xcodebuild -project SolaPraise.xcodeproj -scheme SolaPraise -showdestinations 2>/dev/null \
    | grep "variant:Designed for" | head -1 | sed -E 's/.*id:([^,]+),.*/\1/')
if [ -z "$MAC_ID" ]; then
    echo "This Mac is not offered as a destination (Apple silicon is needed)." >&2
    exit 1
fi

[ -f Secrets.xcconfig ] || { echo "Secrets.xcconfig is missing." >&2; exit 1; }
command -v xcodegen >/dev/null && xcodegen generate --quiet

echo "Building for this Mac…"
xcodebuild -project SolaPraise.xcodeproj -scheme SolaPraise -configuration Release \
    -destination "id=$MAC_ID,arch=arm64" -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates build -quiet

BUILT="$DERIVED/Build/Products/Release-iphoneos/SolaPraise.app"

# The running copy quit first, so the new one is what opens.
osascript -e 'quit app id "com.juyoungkim.solapraise"' 2>/dev/null || true
pkill -f "Wrapper/SolaPraise.app/SolaPraise" 2>/dev/null || true

rm -rf "$TARGET"
mkdir -p "$TARGET/Wrapper"
ditto "$BUILT" "$TARGET/Wrapper/SolaPraise.app"
ln -s Wrapper/SolaPraise.app "$TARGET/WrappedBundle"

open "$TARGET"
echo "Installed $TARGET ($(git rev-parse --short HEAD))"
echo "If no window appears, look for a macOS prompt about the developer."
