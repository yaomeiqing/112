#!/bin/bash
# 在有 Mac（Xcode 已安装）的机器上，用自签 P12 + 描述文件编译 IPA
# 用法：
#   bash build-ipa.sh <cert.p12> <p12密码> <profile.mobileprovision> [export_method: ad-hoc|development]
set -e

P12="${1:?缺少 P12 路径}"
P12_PASS="${2:?缺少 P12 密码}"
PROFILE="${3:?缺少 mobileprovision 路径}"
METHOD="${4:-ad-hoc}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== 1/5 导入证书到临时钥匙串 =="
security create-keychain -p actions build.keychain
security default-keychain -s build.keychain
security unlock-keychain -p actions build.keychain
security import "$P12" -k build.keychain -P "$P12_PASS" -A
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k actions build.keychain

echo "== 2/5 安装描述文件 =="
mkdir -p ~/Library/MobileDevice/Provisioning\ Profiles
cp "$PROFILE" ~/Library/MobileDevice/Provisioning\ Profiles/
PROFILE_PLIST=$(mktemp)
security cms -D -i "$PROFILE" > "$PROFILE_PLIST"
PROFILE_NAME=$(/usr/libexec/PlistBuddy -c "Print :Name" "$PROFILE_PLIST")
TEAM_ID=$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" "$PROFILE_PLIST")
echo "profile=$PROFILE_NAME team=$TEAM_ID"

echo "== 3/5 回填 Team ID =="
cp BerryChicPOS.entitlements BerryChicPOS.entitlements.bak
sed -i '' "s/TEAMID/$TEAM_ID/g" BerryChicPOS.entitlements

echo "== 4/5 xcodebuild archive =="
rm -rf ../build-ios && mkdir -p ../build-ios
xcodebuild archive \
  -project BerryChicPOS.xcodeproj \
  -scheme BerryChicPOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath ../build-ios/BerryChicPOS.xcarchive \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PROVISIONING_PROFILE_SPECIFIER="$PROFILE_NAME" \
  CODE_SIGN_ENTITLEMENTS="$ROOT/BerryChicPOS.entitlements"

echo "== 5/5 导出 IPA =="
cat > ../build-ios/ExportOptions.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>${METHOD}</string>
  <key>teamID</key><string>${TEAM_ID}</string>
  <key>signingStyle</key><string>manual</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>site.berrychic.pos.native</key><string>${PROFILE_NAME}</string>
  </dict>
  <key>compileBitcode</key><false/>
  <key>stripSwiftSymbols</key><true/>
  <key>destination</key><string>export</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive \
  -archivePath ../build-ios/BerryChicPOS.xcarchive \
  -exportOptionsPlist ../build-ios/ExportOptions.plist \
  -exportPath ../build-ios/ipa

mv BerryChicPOS.entitlements.bak BerryChicPOS.entitlements
echo "完成：$ROOT/../build-ios/ipa/ 下的 .ipa 可直接用全能签 / 爱思助手安装"
