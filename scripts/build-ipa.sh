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
security set-keychain-settings -lut 21600 build.keychain
security list-keychains -d user -s build.keychain $(security list-keychains -d user | sed 's/"//g' | tr '\n' ' ')
security default-keychain -s build.keychain
security unlock-keychain -p actions build.keychain
# 现代 PBES2/AES-256 的 P12 在 macOS security 里会报 MAC verification failed，
# 自动转成 PBE-SHA1-3DES 再导入；也可直接传入已转换好的 cert-legacy.p12。
if ! security import "$P12" -k build.keychain -P "$P12_PASS" -A 2>/dev/null; then
  echo "证书为现代加密格式，转换为 3DES 后重新导入"
  BUNDLE=$(mktemp)
  LEGACY=$(mktemp)
  openssl pkcs12 -in "$P12" -passin pass:"$P12_PASS" -nodes -out "$BUNDLE"
  openssl pkcs12 -export -in "$BUNDLE" -out "$LEGACY" -passout pass:"$P12_PASS" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
  security import "$LEGACY" -k build.keychain -P "$P12_PASS" -A
fi
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k actions build.keychain
security find-identity -v -p codesigning build.keychain

echo "== 2/5 安装描述文件 =="
mkdir -p ~/Library/MobileDevice/Provisioning\ Profiles
cp "$PROFILE" ~/Library/MobileDevice/Provisioning\ Profiles/
PROFILE_PLIST=$(mktemp)
security cms -D -i "$PROFILE" > "$PROFILE_PLIST"
PROFILE_NAME=$(/usr/libexec/PlistBuddy -c "Print :Name" "$PROFILE_PLIST")
TEAM_ID=$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" "$PROFILE_PLIST")
echo "profile=$PROFILE_NAME team=$TEAM_ID"

echo "== 3/5 xcodebuild archive =="
rm -rf ../build-ios && mkdir -p ../build-ios
xcodebuild archive \
  -project BerryChicPOS.xcodeproj \
  -scheme BerryChicPOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath ../build-ios/BerryChicPOS.xcarchive \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="iPhone Distribution" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PROVISIONING_PROFILE_SPECIFIER="$PROFILE_NAME"

echo "== 4/5 导出 IPA =="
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
    <key>io.persimmon8379.onyx7959</key><string>${PROFILE_NAME}</string>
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

echo "== 5/5 完成 =="
ls -la ../build-ios/ipa/
echo "IPA 路径：$ROOT/../build-ios/ipa/ 下的 .ipa，可直接用全能签 / 爱思助手安装"
