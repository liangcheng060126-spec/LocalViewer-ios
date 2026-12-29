#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
derived="$root/build/DerivedData"
out="$root/build/ios-artifacts"
xcodebuild -version
xcrun swift --version
xcrun --sdk iphoneos --show-sdk-version
xcode_version="$(xcodebuild -version | awk '/^Xcode / {print $2}')"
test "$xcode_version" = 16.4
python3 scripts/verify-ios.py
plutil -lint Config/Info.plist Resources/PrivacyInfo.xcprivacy
plutil -lint Resources/en.lproj/Localizable.strings Resources/zh-Hans.lproj/Localizable.strings
plutil -lint Resources/en.lproj/InfoPlist.strings Resources/zh-Hans.lproj/InfoPlist.strings
swift test -Xswiftc -warnings-as-errors
python3 scripts/prepare-vlc.py
bash scripts/install-xcodegen.sh
lock_dir="$root/LocalViewerReader.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$lock_dir"
cp Config/Package.resolved "$lock_dir/Package.resolved"
packages="$derived/SourcePackages"
# Resolution may fetch the pinned repositories/submodule; never choose newer versions.
xcodebuild -resolvePackageDependencies \
  -project LocalViewerReader.xcodeproj -scheme LocalViewerReader \
  -clonedSourcePackagesDirPath "$packages" \
  -onlyUsePackageVersionsFromResolvedFile
python3 scripts/verify-smb-package.py "$packages" "$lock_dir/Package.resolved"
xcodebuild -list -project LocalViewerReader.xcodeproj \
  -clonedSourcePackagesDirPath "$packages" \
  -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution
channel="${LV_BUILD_CHANNEL:-local}"
[[ "$channel" == github || "$channel" == codemagic || "$channel" == local ]]
xcodebuild \
  -project LocalViewerReader.xcodeproj \
  -scheme LocalViewerReader \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived" \
  -clonedSourcePackagesDirPath "$packages" \
  -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ONLY_ACTIVE_ARCH=NO \
  ARCHS=arm64 \
  LV_BUILD_CHANNEL="$channel" \
  build
app="$derived/Build/Products/Release-iphoneos/LocalViewerReader.app"
plist="$app/Info.plist"
test -d "$app"
test -f "$plist"
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist"; }
test "$(read_plist DTPlatformName)" = iphoneos
test "$(read_plist CFBundleIdentifier)" = moe.tarsin.localviewer.ios
test "$(read_plist MinimumOSVersion)" = "16.0"
executable="$(read_plist CFBundleExecutable)"
test "$executable" = LocalViewerReader
test -x "$app/$executable"
archs="$(xcrun lipo -archs "$app/$executable")"
[[ "$archs" == arm64 ]]
platform="$(xcrun vtool -show-build "$app/$executable")"
echo "$platform"
echo "$platform" | awk '/platform/ { if ($2 == "IOS") ok=1; else bad=1 } END { exit !(ok && !bad) }'
version="$(read_plist CFBundleShortVersionString)"
build="$(read_plist CFBundleVersion)"
test "$version" = 1.1.3
test "$build" = 10
test -n "$(read_plist NSFaceIDUsageDescription)"
for language in en zh-Hans; do
  test -n "$(/usr/libexec/PlistBuddy -c 'Print :NSFaceIDUsageDescription' "$app/$language.lproj/InfoPlist.strings")"
done
python3 scripts/verify-smb-package.py "$packages" "$lock_dir/Package.resolved"
smb="$app/Frameworks/AMSMB2.framework"
test -d "$smb"
smb_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$smb/Info.plist")"
test "$smb_executable" = AMSMB2
test -f "$smb/$smb_executable"
test "$(xcrun lipo -archs "$smb/$smb_executable")" = arm64
xcrun vtool -show-build "$smb/$smb_executable" | awk '/platform/ { if ($2 == "IOS") ok=1; else bad=1 } END { exit !(ok && !bad) }'
xcrun otool -L "$app/$executable" | grep -F '@rpath/AMSMB2.framework/AMSMB2'
xcrun otool -D "$smb/$smb_executable" | grep -F '@rpath/AMSMB2.framework/AMSMB2'
xcrun otool -L "$app/$executable" | grep -F '@rpath/MobileVLCKit.framework/MobileVLCKit'
python3 scripts/audit-embedded-frameworks.py "$app"
test ! -f "$app/embedded.mobileprovision"
test ! -d "$app/_CodeSignature"
test -f "$app/Assets.car"
test -f "$app/en.lproj/Localizable.strings"
test -f "$app/zh-Hans.lproj/Localizable.strings"
test -f "$app/PrivacyInfo.xcprivacy"
mkdir -p "$out"
package="$(mktemp -d)"
trap 'rm -rf "$package"' EXIT
mkdir -p "$package/Payload"
ditto "$app" "$package/Payload/LocalViewerReader.app"
name="LocalViewerReader-$version-$build-ios-arm64-unsigned.ipa"
(
  cd "$package"
  /usr/bin/zip -qry "$name" Payload
)
unzip -tq "$package/$name"
python3 scripts/verify-ipa-permissions.py "$package/$name"
unzip -Z1 "$package/$name" | python3 -c 'import sys; p="Payload/LocalViewerReader.app/"; names=set(sys.stdin.read().splitlines()); required={p+x for x in ["LocalViewerReader","Info.plist","Assets.car","en.lproj/Localizable.strings","zh-Hans.lproj/Localizable.strings","en.lproj/InfoPlist.strings","zh-Hans.lproj/InfoPlist.strings","PrivacyInfo.xcprivacy","MobileVLCKit-COPYING.txt","Frameworks/AMSMB2.framework/AMSMB2","Frameworks/MobileVLCKit.framework/MobileVLCKit"]}; assert required <= names'
mv "$package/$name" "$out/$name"
(
  cd "$out"
  shasum -a 256 "$name" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)
