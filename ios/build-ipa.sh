#!/bin/bash
# 在 Mac 上本地打包（需要装 Xcode）。用法：
#   sh ios/build-ipa.sh            # 只编译，出未签名 ipa
#   sh ios/build-ipa.sh 你的TeamID  # 用你的开发者账号签名，可直接装到设备
set -e
cd "$(dirname "$0")/.."

SRC=$(ls *.html | head -1)
echo "== 待打包网页: $SRC ($(wc -c < "$SRC") 字节)"

TEAM="$1"
EXTRA=()
if [ -n "$TEAM" ]; then
  echo "== 使用开发者团队: $TEAM"
  EXTRA=(-allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic)
else
  echo "== 未指定团队，输出未签名 ipa（需自签工具安装）"
  EXTRA=(CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO)
fi

xcodebuild \
  -project ios/ZhiyueTiku.xcodeproj \
  -scheme ZhiyueTiku \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CURRENT_PROJECT_VERSION="$(date +%Y%m%d%H%M)" \
  "${EXTRA[@]}" \
  build

APP="build/Build/Products/Release-iphoneos/ZhiyueTiku.app"
echo "== 包内网页: $(wc -c < "$APP/www/index.html") 字节"
rm -rf out && mkdir -p out/Payload
cp -R "$APP" out/Payload/
( cd out && zip -qry ZhiyueTiku-unsigned.ipa Payload )
echo "== 完成: $(pwd)/out/ZhiyueTiku-unsigned.ipa"
