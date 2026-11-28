#!/usr/bin/env bash
# iOS build helper. Runs on a Mac with Xcode 15+; spends no GitHub minutes.
#
#   scripts/ios.sh setup        install XcodeGen (Homebrew) and generate the Xcode project
#   scripts/ios.sh test         run unit tests on an iPhone simulator
#   scripts/ios.sh testflight   archive and upload a build to App Store Connect / TestFlight
#
# Needs two values, kept out of git:
#   DEVELOPMENT_TEAM   your Apple Team ID (Xcode > Settings > Accounts, or developer.apple.com > Membership)
#   BUNDLE_ID          app id, default game.dustbloom.app
# Put them in client/.env.local (ignored by git), e.g.
#   DEVELOPMENT_TEAM=ABCDE12345
#   BUNDLE_ID=game.dustbloom.app
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLIENT="$ROOT/client"
BUILD="$ROOT/build/ios"

if [[ -f "$CLIENT/.env.local" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$CLIENT/.env.local"
  set +a
fi
export BUNDLE_ID="${BUNDLE_ID:-game.dustbloom.app}"
export DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

# Optional App Store Connect API key, so archive and upload do not depend on the Apple ID
# signed in to Xcode (that sign-in lapses and export fails with "App Store Connect access ... is required").
# Put in client/.env.local (never in git):
#   ASC_KEY_ID=ABC123DEFG
#   ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
#   ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_ABC123DEFG.p8   (this is the default)
ASC_AUTH=()
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
  ASC_KEY_PATH="${ASC_KEY_PATH/#\~/$HOME}"
  if [[ ! -f "$ASC_KEY_PATH" ]]; then
    echo "ASC key file not found: $ASC_KEY_PATH" >&2
    exit 1
  fi
  ASC_AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  echo "Signing in to App Store Connect with API key ${ASC_KEY_ID:0:2}… (not the Xcode account)"
fi

generate() {
  if ! command -v xcodegen >/dev/null; then
    echo "Installing XcodeGen with Homebrew..."
    brew install xcodegen
  fi
  (cd "$CLIENT" && xcodegen generate --quiet)
  echo "Generated client/Dustbloom.xcodeproj"
}

simulator() {
  # newest available iPhone simulator
  xcrun simctl list devices available | grep -Eo 'iPhone [^(]+' | sed 's/ *$//' | tail -1
}

cmd="${1:-}"
case "$cmd" in
  setup)
    generate
    ;;
  test)
    generate
    sim="$(simulator)"
    echo "Testing on: $sim"
    xcodebuild test \
      -project "$CLIENT/Dustbloom.xcodeproj" -scheme Dustbloom \
      -destination "platform=iOS Simulator,name=$sim" \
      -quiet
    ;;
  testflight)
    if [[ -z "$DEVELOPMENT_TEAM" ]]; then
      echo "Set DEVELOPMENT_TEAM in client/.env.local first (see the top of this script)." >&2
      exit 1
    fi
    generate
    build_number="$(date +%Y%m%d%H%M)"
    rm -rf "$BUILD" && mkdir -p "$BUILD"
    xcodebuild archive \
      -project "$CLIENT/Dustbloom.xcodeproj" -scheme Dustbloom \
      -destination "generic/platform=iOS" \
      -archivePath "$BUILD/Dustbloom.xcarchive" \
      -allowProvisioningUpdates ${ASC_AUTH[@]+"${ASC_AUTH[@]}"} \
      CURRENT_PROJECT_VERSION="$build_number" \
      -quiet
    sed "s/__TEAM__/$DEVELOPMENT_TEAM/" "$ROOT/scripts/ExportOptions.plist" > "$BUILD/ExportOptions.plist"
    # destination=upload sends the build straight to App Store Connect using
    # the Apple ID signed in to Xcode; no passwords live in this repo.
    xcodebuild -exportArchive \
      -archivePath "$BUILD/Dustbloom.xcarchive" \
      -exportOptionsPlist "$BUILD/ExportOptions.plist" \
      -exportPath "$BUILD/export" \
      -allowProvisioningUpdates ${ASC_AUTH[@]+"${ASC_AUTH[@]}"}
    echo "Uploaded build $build_number. It appears in TestFlight after Apple's processing (usually 5-30 min)."
    ;;
  *)
    sed -n '2,13p' "$0"
    exit 1
    ;;
esac
