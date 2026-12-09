#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_FILE="${PROJECT_ROOT}/GlassPad.xcodeproj"
SCHEME="GlassPad"

BUILD_ROOT="${PROJECT_ROOT}/build"
ARCHIVE_PATH="${BUILD_ROOT}/GlassPad.xcarchive"
DIST_DIR="${PROJECT_ROOT}/dist"
STAGING_DIR="${BUILD_ROOT}/dmg_staging"
RW_DMG="${BUILD_ROOT}/GlassPad-temp.dmg"
FINAL_DMG="${DIST_DIR}/GlassPad-1.1.0-by-151kmh.dmg"
APP_DIST="${DIST_DIR}/GlassPad.app"
VOLUME_NAME="GlassPad"

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

echo "==> [1/6] Cleaning previous build/dist artifacts..."
rm -rf "${BUILD_ROOT}" "${DIST_DIR}"
mkdir -p "${BUILD_ROOT}" "${DIST_DIR}" "${STAGING_DIR}"

if [[ ! -f "${SCRIPT_DIR}/assets/dmg_background.png" || ! -f "${SCRIPT_DIR}/assets/VolumeIcon.icns" ]]; then
    echo "==> Generating visual assets..."
    swift "${SCRIPT_DIR}/generate_assets.swift"
fi

# Clean up any previously mounted GlassPad volumes so Finder layout targets our exact volume cleanly
for mounted in /Volumes/GlassPad*; do
    if [[ -d "${mounted}" ]]; then
        hdiutil detach "${mounted}" -quiet || hdiutil detach "${mounted}" -force -quiet || true
    fi
done

echo "==> [2/6] Building Universal Binary (arm64 + x86_64) Release archive..."
xcodebuild archive \
    -project "${PROJECT_FILE}" \
    -scheme "${SCHEME}" \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -archivePath "${ARCHIVE_PATH}" \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGN_STYLE=Manual \
    ENABLE_HARDENED_RUNTIME=YES \
    | tee "${BUILD_ROOT}/release-archive.log"

ARCHIVED_APP="${ARCHIVE_PATH}/Products/Applications/GlassPad.app"
if [[ ! -d "${ARCHIVED_APP}" ]]; then
    echo "ERROR: Archived app not found at ${ARCHIVED_APP}" >&2
    exit 1
fi

ditto "${ARCHIVED_APP}" "${APP_DIST}"
find "${APP_DIST}" -name ".DS_Store" -delete || true

echo "==> [3/6] Signing Release .app + Nested Dock Shortcut with Hardened Runtime (identity: ${SIGN_IDENTITY})..."
SIGN_ARGS=(
    --force
    --deep
    --options runtime
    --entitlements "${PROJECT_ROOT}/GlassPad/Resources/GlassPad.entitlements"
    --sign "${SIGN_IDENTITY}"
)
if [[ "${SIGN_IDENTITY}" != "-" ]]; then
    SIGN_ARGS+=(--timestamp)
fi
INNER_SHORTCUT="${APP_DIST}/Contents/Library/GlassPad Launcher.app"
if [[ ! -d "${INNER_SHORTCUT}" ]]; then
    echo "ERROR: Nested GlassPad Launcher.app not found inside ${APP_DIST}/Contents/Library" >&2
    exit 1
fi
codesign "${SIGN_ARGS[@]}" "${INNER_SHORTCUT}/Contents/MacOS/GlassPad Launcher"
codesign "${SIGN_ARGS[@]}" "${INNER_SHORTCUT}"
codesign "${SIGN_ARGS[@]}" "${APP_DIST}"

echo "==> Verifying Universal Binary & Code Signatures..."
lipo -info "${APP_DIST}/Contents/MacOS/GlassPad"
lipo -info "${INNER_SHORTCUT}/Contents/MacOS/GlassPad Launcher"
codesign --verify --deep --strict --verbose=2 "${INNER_SHORTCUT}"
codesign --verify --deep --strict --verbose=2 "${APP_DIST}"

echo "==> [4/6] Preparing DMG staging layout..."
ditto "${APP_DIST}" "${STAGING_DIR}/GlassPad.app"
ln -s /Applications "${STAGING_DIR}/Applications"

mkdir -p "${STAGING_DIR}/.background"
cp "${SCRIPT_DIR}/assets/dmg_background.png" "${STAGING_DIR}/.background/dmg_background.png"
cp "${SCRIPT_DIR}/assets/VolumeIcon.icns" "${STAGING_DIR}/.VolumeIcon.icns"

echo "==> [5/6] Creating writable DMG and applying Finder drag-to-install layout..."
hdiutil create \
    -volname "${VOLUME_NAME}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -fs HFS+ \
    -size 32m \
    -format UDRW \
    "${RW_DMG}"

ATTACH_PLIST="${BUILD_ROOT}/attach.plist"
hdiutil attach -readwrite -noverify -noautoopen -plist "${RW_DMG}" > "${ATTACH_PLIST}"
MOUNT_POINT="$(python3 -c '
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    pl = plistlib.load(f)
for e in pl.get("system-entities", []):
    if "mount-point" in e:
        print(e["mount-point"])
        break
' "${ATTACH_PLIST}")"

if [[ -z "${MOUNT_POINT}" ]]; then
    echo "ERROR: Failed to resolve DMG mount point." >&2
    exit 1
fi

# Ensure .background is readable by Finder while assigning background picture alias, then hide dotfiles afterward
if command -v chflags >/dev/null 2>&1; then
    chflags nohidden "${MOUNT_POINT}/.background" "${MOUNT_POINT}/.background/dmg_background.png" || true
fi

# Style Finder DMG window and push hidden dotfiles far off-canvas even if "Show Hidden Files" is enabled
perl -e 'alarm shift; exec @ARGV' 20 osascript <<EOF || echo "WARN: Finder AppleScript layout skipped or timed out; DMG remains fully functional."
tell application "Finder"
    tell disk "${VOLUME_NAME}"
        open
        delay 0.6
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        try
            set pathbar visible of container window to false
        end try
        try
            set sidebar width of container window to 0
        end try
        set the bounds of container window to {200, 140, 860, 568}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set bgFile to (POSIX file "${MOUNT_POINT}/.background/dmg_background.png") as alias
        set background picture of viewOptions to bgFile
        set position of item "GlassPad.app" of container window to {175, 195}
        set position of item "Applications" of container window to {485, 195}
        try
            set position of item ".background" of container window to {1100, 1100}
        end try
        try
            set position of item ".fseventsd" of container window to {1200, 1100}
        end try
        try
            set position of item ".VolumeIcon.icns" of container window to {1300, 1100}
        end try
        try
            set position of item ".DS_Store" of container window to {1400, 1100}
        end try
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF
sleep 1

# Re-apply custom volume icon & hidden attributes after Finder writes .DS_Store
if [[ ! -f "${MOUNT_POINT}/.VolumeIcon.icns" ]]; then
    cp "${SCRIPT_DIR}/assets/VolumeIcon.icns" "${MOUNT_POINT}/.VolumeIcon.icns"
fi
if command -v chflags >/dev/null 2>&1; then
    chflags hidden "${MOUNT_POINT}/.background" "${MOUNT_POINT}/.VolumeIcon.icns" || true
    [[ -e "${MOUNT_POINT}/.fseventsd" ]] && chflags hidden "${MOUNT_POINT}/.fseventsd" || true
    [[ -e "${MOUNT_POINT}/.DS_Store" ]] && chflags hidden "${MOUNT_POINT}/.DS_Store" || true
fi
if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "${MOUNT_POINT}" || true
    SetFile -a V "${MOUNT_POINT}/.VolumeIcon.icns" || true
    SetFile -a V "${MOUNT_POINT}/.background" || true
elif xcrun --find SetFile >/dev/null 2>&1; then
    SETFILE_BIN="$(xcrun --find SetFile)"
    "${SETFILE_BIN}" -a C "${MOUNT_POINT}" || true
    "${SETFILE_BIN}" -a V "${MOUNT_POINT}/.VolumeIcon.icns" || true
    "${SETFILE_BIN}" -a V "${MOUNT_POINT}/.background" || true
fi

sync
hdiutil detach "${MOUNT_POINT}" -quiet || hdiutil detach "${MOUNT_POINT}" -force -quiet

echo "==> [6/6] Converting to compressed read-only DMG..."
hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -o "${FINAL_DMG}"

# Clean temporary staging/build .app copies and unregister them from LaunchServices so they never shadow /Applications/GlassPad.app in macOS Apps.
LSREGISTER_BIN="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREGISTER_BIN}" ]]; then
    "${LSREGISTER_BIN}" -u "${STAGING_DIR}/GlassPad.app" >/dev/null 2>&1 || true
    "${LSREGISTER_BIN}" -u "${ARCHIVED_APP}" >/dev/null 2>&1 || true
    "${LSREGISTER_BIN}" -u "${APP_DIST}" >/dev/null 2>&1 || true
fi
rm -rf "${STAGING_DIR}" "${RW_DMG}"

if [[ "${SIGN_IDENTITY}" != "-" ]]; then
    codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${FINAL_DMG}"
    if [[ -n "${NOTARY_PROFILE}" ]]; then
        echo "==> Submitting DMG for Apple notarization (profile: ${NOTARY_PROFILE})..."
        xcrun notarytool submit "${FINAL_DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait
        xcrun stapler staple "${FINAL_DMG}"
    fi
fi

echo "==> Build & Packaging Complete!"
echo "    Release App: ${APP_DIST}"
echo "    Release DMG: ${FINAL_DMG}"
