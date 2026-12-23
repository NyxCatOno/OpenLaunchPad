# Developer ID distribution helpers, sourced by release.sh.
profile=${OPENLAUNCHPAD_NOTARY_PROFILE:-openlaunchpad-notary}

select_identity() {
    identities=$(security find-identity -v -p codesigning |
        awk '/"Developer ID Application: / {print $2}')
    identity=${OPENLAUNCHPAD_SIGNING_IDENTITY:-$identities}
    [ "${#identity}" = 40 ] && printf '%s\n' "$identities" | grep -Fxq "$identity" ||
        fail "set OPENLAUNCHPAD_SIGNING_IDENTITY to one valid Developer ID Application certificate SHA-1 from security find-identity -v -p codesigning"
}

sign_code() {
    codesign --force --sign "$identity" --timestamp --options runtime "$@"
}

sign_app() {
    frameworks="$agent/Contents/Frameworks"
    sparkle="$frameworks/Sparkle.framework/Versions/B"
    cp "$sparkle_dir/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
    # Sparkle 2.6+ preserves only the downloader's entitlements. Sign inside out.
    sign_code "$sparkle/XPCServices/Installer.xpc"
    sign_code --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
    sign_code "$sparkle/Autoupdate"
    sign_code "$sparkle/Updater.app"
    for framework in "$frameworks"/*.framework; do
        sign_code "$framework"
    done
    sign_code "$agent"
    sign_code "$app"
}

verify_app() (
    app=$1
    agent="$app/Contents/Library/LoginItems/OpenLaunchPadAgent.app"
    for plist in "$app/Contents/Info.plist" "$agent/Contents/Info.plist"; do
        [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" = "$version" ] || fail "$plist is not $version"
        [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" = "$build" ] || fail "$plist is not build $build"
    done
    plist="$app/Contents/Info.plist"
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$plist")" = "$feed_url" ] || fail "the update feed is not $feed_url"
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" = "$(public_key)" ] || fail "the app's update key is wrong"
    [ -f "$agent/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle" ] || fail "Sparkle.framework is missing"
    for binary in "$app/Contents/MacOS/OpenLaunchPad" "$agent/Contents/MacOS/OpenLaunchPadAgent"; do
        [ "$(lipo -archs "$binary")" = arm64 ] || fail "$binary is not arm64"
    done
    codesign --verify --deep --strict "$app"
    team=$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    [ -n "$team" ] || fail "missing Developer ID team"
    find "$app" -type f -perm +111 -print | while IFS= read -r binary; do
        info=$(codesign -dvvv "$binary" 2>&1)
        printf '%s\n' "$info" | grep -q '^Authority=Developer ID Application:' || fail "wrong certificate on $binary"
        printf '%s\n' "$info" | grep -Fxq "TeamIdentifier=$team" || fail "wrong team on $binary"
        printf '%s\n' "$info" | grep -q '^Timestamp=' || fail "missing secure timestamp on $binary"
        printf '%s\n' "$info" | grep -q '^CodeDirectory .*flags=.*runtime' || fail "missing Hardened Runtime on $binary"
        if codesign -d --entitlements - --xml "$binary" 2>/dev/null | grep -q 'com.apple.security.get-task-allow'; then
            fail "debug entitlement on $binary"
        fi
    done
)

# Keep the submission ID so a network interruption doesn't require another upload.
notarize_item() (
    name=$1 archive=$2 target=$3
    submit="$out_dir/$name-submit.json"
    result="$out_dir/$name-result.json"
    if [ ! -s "$submit" ]; then
        xcrun notarytool submit "$archive" -p "$profile" -f json > "$submit.tmp"
        mv "$submit.tmp" "$submit"
    fi
    id=$(plutil -extract id raw "$submit")
    step "Apple notarization of $name ($id)"
    if [ ! -s "$result" ]; then
        xcrun notarytool wait "$id" -p "$profile" -f json > "$result.tmp"
        mv "$result.tmp" "$result"
    fi
    status=$(plutil -extract status raw "$result")
    if [ "$status" != Accepted ]; then
        xcrun notarytool log "$id" -p "$profile" "$out_dir/$name-log.json"
        fail "$name notarization: $status. See $out_dir/$name-log.json"
    fi
    if ! xcrun stapler validate -q "$target" >/dev/null 2>&1; then
        xcrun stapler staple "$target"
    fi
    xcrun stapler validate "$target"
)

assess_app() {
    verify_app "$1"
    xcrun stapler validate "$1"
    syspolicy_check distribution "$1"
    spctl --assess --type execute --verbose=2 "$1"
}

assess_dmg() (
    hdiutil verify "$dmg" >/dev/null
    codesign --verify --strict "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
    mount=$(mktemp -d "$out_dir/mount.XXXXXXXX")
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg" >/dev/null
    trap 'hdiutil detach "$mount" >/dev/null && { [ ! -d "$mount" ] || rmdir "$mount"; }' EXIT
    assess_app "$mount/OpenLaunchPad.app"
)

notarize_release() {
    if [ -s "$dmg.sha256" ]; then
        verify_release
        return
    fi
    zip="$out_dir/OpenLaunchPad.zip"
    if [ ! -s "$out_dir/app-submit.json" ]; then
        ditto -c -k --keepParent "$app" "$zip"
    fi
    notarize_item app "$zip" "$app"
    assess_app "$app"

    if [ ! -e "$dmg" ]; then
        step "Package and sign the stapled app"
        staging=$(mktemp -d "$out_dir/dmg.XXXXXXXX")
        ditto "$app" "$staging/OpenLaunchPad.app"
        ln -s /Applications "$staging/Applications"
        hdiutil create -volname OpenLaunchPad -srcfolder "$staging" -fs HFS+ -format UDZO \
            -imagekey zlib-level=9 "$out_dir/unsigned.dmg" >/dev/null
        codesign --sign "$identity" --timestamp --identifier org.openlaunchpad.OpenLaunchPad.dmg "$out_dir/unsigned.dmg"
        mv "$out_dir/unsigned.dmg" "$dmg"
    fi
    codesign --verify --strict "$dmg"
    notarize_item dmg "$dmg" "$dmg"
    assess_dmg
    # Stapling changes the bytes Sparkle and the release checksum must cover.
    (cd "$out_dir" && shasum -a 256 OpenLaunchPad.dmg > OpenLaunchPad.dmg.sha256)
    cat "$dmg.sha256"
}

verify_release() {
    [ -s "$dmg.sha256" ] || fail "run scripts/release.sh notarize $version $build first"
    (cd "$out_dir" && shasum -a 256 -c OpenLaunchPad.dmg.sha256)
    assess_dmg
}
