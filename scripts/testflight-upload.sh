#!/bin/bash
#
# Builds the app for iPhone, signs it for the App Store and uploads it to
# TestFlight. Runs on a macOS CI runner; .github/workflows/testflight.yml
# calls it. It cannot run on Linux.
#
# It needs four values in the environment:
#   ASC_KEY_ID, ASC_ISSUER_ID   the App Store Connect API key's ids
#   ASC_KEY_P8                  the contents of the key's .p8 file
#   BUILD_NUMBER                a number higher than any build uploaded before
# Set SKIP_UPLOAD=1 to stop after signing and checking, without uploading.
#
# How the signing works, and why it is in three steps:
#
# 1. The archive is built unsigned. Automatic signing at archive time wants a
#    development certificate, and on a fresh runner Xcode would create a new
#    one on every run until the account's limit is reached.
# 2. An unsigned build carries no entitlements, and without the App Group
#    entitlement the app crashes at launch. So the widget and then the app are
#    signed ad hoc with their entitlements files, plus the app identifier and
#    team that Xcode would have added.
# 3. The export signs for real. With the API key and -allowProvisioningUpdates,
#    Xcode uses Apple's cloud-managed distribution certificate and creates the
#    App Store profiles, keeping the entitlements from step 2.
#
# Before uploading, the script checks that the signed app and widget carry a
# distribution signature, the App Group, and every entitlement their
# entitlements files list, and stops if anything is missing.

set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT="Anchor/Anchor.xcodeproj"
TEAM="FY82C3KSM7"
APP_BUNDLE_ID="com.rsterenchak.Anchor"
WIDGET_BUNDLE_ID="com.rsterenchak.Anchor.AnchorWidget"
APP_ENTITLEMENTS="Anchor/Anchor/Anchor.entitlements"
WIDGET_ENTITLEMENTS="Anchor/AnchorWidgetExtension.entitlements"
APP_GROUP="group.com.rsterenchak.anchor"

: "${ASC_KEY_ID:?ASC_KEY_ID is not set}"
: "${ASC_ISSUER_ID:?ASC_ISSUER_ID is not set}"
: "${ASC_KEY_P8:?ASC_KEY_P8 is not set}"
: "${BUILD_NUMBER:?BUILD_NUMBER is not set}"

WORK="${RUNNER_TEMP:-$(mktemp -d)}/testflight"
ARCHIVE="$WORK/Anchor.xcarchive"
EXPORT="$WORK/export"
rm -rf "$WORK"
mkdir -p "$WORK"

# xcodebuild and altool both look for the key here.
KEY_DIR="$HOME/.appstoreconnect/private_keys"
KEY="$KEY_DIR/AuthKey_$ASC_KEY_ID.p8"
mkdir -p "$KEY_DIR"
printf '%s\n' "$ASC_KEY_P8" > "$KEY"
chmod 600 "$KEY"
if ! grep -q "BEGIN PRIVATE KEY" "$KEY"; then
    echo "== Failed: ASC_KEY_P8 does not look like a .p8 key file (no BEGIN PRIVATE KEY line)."
    exit 1
fi

xcodebuild -version
echo "== Archiving build $BUILD_NUMBER, unsigned"
xcodebuild archive \
    -quiet \
    -project "$PROJECT" \
    -scheme Anchor \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    INFOPLIST_KEY_ITSAppUsesNonExemptEncryption=NO

APP="$ARCHIVE/Products/Applications/Anchor.app"
WIDGET="$APP/PlugIns/AnchorWidgetExtension.appex"
for bundle in "$APP" "$WIDGET"; do
    if [ ! -d "$bundle" ]; then
        echo "== Failed: expected $bundle in the archive. Found:"
        find "$ARCHIVE/Products" -maxdepth 4 | head -40
        exit 1
    fi
done

echo "== Signing ad hoc with entitlements"
# Writes the target's entitlements file plus the two identifiers Xcode adds.
entitlements_for() {
    local source="$1" bundle_id="$2" out="$3"
    cp "$source" "$out"
    /usr/libexec/PlistBuddy \
        -c "Add :application-identifier string $TEAM.$bundle_id" \
        -c "Add :com.apple.developer.team-identifier string $TEAM" \
        -c "Add :get-task-allow bool false" \
        "$out"
}
entitlements_for "$WIDGET_ENTITLEMENTS" "$WIDGET_BUNDLE_ID" "$WORK/widget.entitlements"
entitlements_for "$APP_ENTITLEMENTS" "$APP_BUNDLE_ID" "$WORK/app.entitlements"

# Inside out: anything nested first, then the widget, then the app.
if [ -d "$APP/Frameworks" ]; then
    find "$APP/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 |
        while IFS= read -r -d '' item; do codesign --force --sign - "$item"; done
fi
codesign --force --sign - --entitlements "$WORK/widget.entitlements" "$WIDGET"
codesign --force --sign - --entitlements "$WORK/app.entitlements" "$APP"

cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>export</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingStyle</key><string>automatic</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

echo "== Exporting, signed for the App Store"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" \
    -exportPath "$EXPORT" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"

IPA="$(find "$EXPORT" -maxdepth 1 -name '*.ipa' | head -1)"
if [ -z "$IPA" ]; then
    echo "== Failed: the export produced no .ipa. Found:"
    ls -la "$EXPORT" || true
    exit 1
fi

echo "== Checking the signed build"
unzip -q "$IPA" -d "$WORK/ipa"
check_signed() {
    local bundle="$1" name="$2" source="$3"
    local details entitlements key
    details="$(codesign -dvv "$bundle" 2>&1)"
    entitlements="$(codesign -d --entitlements - "$bundle" 2>/dev/null)"
    if ! grep -q "Authority=Apple Distribution" <<<"$details"; then
        echo "== Failed: $name is not signed with an Apple Distribution certificate:"
        grep -E "Authority=|Signature=|TeamIdentifier=" <<<"$details" || true
        exit 1
    fi
    if ! grep -q "$APP_GROUP" <<<"$entitlements"; then
        echo "== Failed: $name is missing the App Group entitlement. It has:"
        echo "$entitlements"
        exit 1
    fi
    # Every entitlement the target's file asks for must have survived the
    # export, so one that the profile dropped cannot ship unnoticed.
    while IFS= read -r key; do
        [ -n "$key" ] || continue
        if ! grep -qF "$key" <<<"$entitlements"; then
            echo "== Failed: $name is missing the $key entitlement from $source. It has:"
            echo "$entitlements"
            exit 1
        fi
        echo "   $name: $key present"
    done < <(sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p' "$source")
    echo "   $name: distribution signature and App Group present"
}
check_signed "$WORK/ipa/Payload/Anchor.app/PlugIns/AnchorWidgetExtension.appex" "the widget" "$WIDGET_ENTITLEMENTS"
check_signed "$WORK/ipa/Payload/Anchor.app" "the app" "$APP_ENTITLEMENTS"

if [ "${SKIP_UPLOAD:-}" = "1" ]; then
    echo "== Stopped before uploading (SKIP_UPLOAD=1). Build $BUILD_NUMBER is signed and checked."
    exit 0
fi

echo "== Uploading build $BUILD_NUMBER to App Store Connect"
if xcrun --find altool >/dev/null 2>&1; then
    set +e
    xcrun altool --upload-app --type ios --file "$IPA" \
        --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" 2>&1 | tee "$WORK/upload.log"
    status=${PIPESTATUS[0]}
    set -e
    if [ "$status" -ne 0 ] || grep -qE "ERROR ITMS|Failed to upload|\*\*\* Error" "$WORK/upload.log"; then
        echo "== Failed: the upload did not succeed."
        exit 1
    fi
else
    # No altool in this Xcode: let xcodebuild export again and upload itself.
    sed -i '' 's#<string>export</string>#<string>upload</string>#' "$WORK/ExportOptions.plist"
    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" \
        -exportOptionsPlist "$WORK/ExportOptions.plist" \
        -exportPath "$WORK/upload" \
        -allowProvisioningUpdates \
        -authenticationKeyPath "$KEY" \
        -authenticationKeyID "$ASC_KEY_ID" \
        -authenticationKeyIssuerID "$ASC_ISSUER_ID"
fi

echo "== Uploaded build $BUILD_NUMBER. Apple processes it before it appears in TestFlight."
