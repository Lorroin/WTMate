#!/usr/bin/env bash
#
# WTMate · 只出「无签名 ipa」
#
#   chmod +x build.sh
#   ./build.sh             # 完整版（含分享扩展）
#   ./build.sh minimal     # 精简版（只有主 App，签名零风险）
#
# 什么时候用 minimal：
#   用爱思助手 / Sideloadly 之类的工具做 Apple ID 自签时，
#   这类工具会自动给主 App 的 Bundle ID 加随机后缀，
#   而 appex 的 Bundle ID 必须以上面的 ID 为前缀，很容易装不上。
#   精简版只有一个 bundle，不存在这个问题。
#
# 产物：build/WTMate-unsigned.ipa
#
set -euo pipefail

MODE="${1:-full}"
PROJECT="WTMate.xcodeproj"
SCHEME="WTMate"
BUILD_DIR="build"
ARCHIVE="${BUILD_DIR}/WTMate.xcarchive"
IPA="${BUILD_DIR}/WTMate-unsigned.ipa"

SPEC="project.yml"
NEED_EXT=1
if [[ "${MODE}" == "minimal" ]]; then
  SPEC="project-minimal.yml"
  NEED_EXT=0
fi

echo "==> 环境检查"
command -v xcodebuild >/dev/null || { echo "缺少 Xcode，请先安装 Xcode 15+"; exit 1; }
command -v xcodegen  >/dev/null || { echo "缺少 xcodegen，执行：brew install xcodegen"; exit 1; }
[[ -f "${SPEC}" ]] || { echo "找不到 ${SPEC}"; exit 1; }
xcodebuild -version

echo "==> 生成工程（${SPEC}）"
rm -rf "${PROJECT}"
xcodegen generate --spec "${SPEC}"

echo "==> 清理旧产物"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo "==> 归档（无签名）"
xcodebuild \
  -project "${PROJECT}" \
  -scheme "${SCHEME}" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "${ARCHIVE}" \
  -derivedDataPath "${BUILD_DIR}/DerivedData" \
  archive \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  DEVELOPMENT_TEAM="" \
  ONLY_ACTIVE_ARCH=NO

echo "==> 打 Payload"
APP_PATH="${ARCHIVE}/Products/Applications/WTMate.app"
[[ -d "${APP_PATH}" ]] || { echo "找不到 ${APP_PATH}"; exit 1; }

# ---------- 完整版结构自检 ----------
# 这些检查放在这里，是为了让配置错误在打包阶段就爆出来，
# 而不是等装到手机上才发现分享面板里没有入口。
if [[ "${NEED_EXT}" == "1" ]]; then
  PB=/usr/libexec/PlistBuddy
  MAIN_ID=$($PB -c 'Print :CFBundleIdentifier' "${APP_PATH}/Info.plist")
  MAIN_VER=$($PB -c 'Print :CFBundleShortVersionString' "${APP_PATH}/Info.plist")
  MAIN_BUILD=$($PB -c 'Print :CFBundleVersion' "${APP_PATH}/Info.plist")
  APPEX="${APP_PATH}/PlugIns/ShareExtension.appex"

  [[ -d "${APPEX}" ]] || { echo "!! 缺少 PlugIns/ShareExtension.appex"; exit 1; }

  APPEX_ID=$($PB -c 'Print :CFBundleIdentifier' "${APPEX}/Info.plist")
  APPEX_VER=$($PB -c 'Print :CFBundleShortVersionString' "${APPEX}/Info.plist")
  APPEX_BUILD=$($PB -c 'Print :CFBundleVersion' "${APPEX}/Info.plist")
  PRINCIPAL=$($PB -c 'Print :NSExtension:NSExtensionPrincipalClass' "${APPEX}/Info.plist")

  echo "    main  ${MAIN_ID}  ${MAIN_VER} (${MAIN_BUILD})"
  echo "    appex ${APPEX_ID}  ${APPEX_VER} (${APPEX_BUILD})"
  echo "    principal ${PRINCIPAL}"

  [[ "${APPEX_ID}" == "${MAIN_ID}.share" ]] || { echo "!! appex Bundle ID 应为 ${MAIN_ID}.share"; exit 1; }
  [[ "${APPEX_VER}" == "${MAIN_VER}" && "${APPEX_BUILD}" == "${MAIN_BUILD}" ]] || { echo "!! appex 与主 App 版本号不一致"; exit 1; }
  [[ "${PRINCIPAL}" == *ShareViewController ]] || { echo "!! NSExtensionPrincipalClass 异常"; exit 1; }
  $PB -c 'Print :NSExtension:NSExtensionAttributes:NSExtensionActivationRule' "${APPEX}/Info.plist" >/dev/null 2>&1 \
    || { echo "!! 缺少 NSExtensionActivationRule，扩展不会出现在分享面板"; exit 1; }

  echo "    结构校验通过"
fi

mkdir -p "${BUILD_DIR}/Payload"
cp -R "${APP_PATH}" "${BUILD_DIR}/Payload/"
( cd "${BUILD_DIR}" && zip -qry "WTMate-unsigned.ipa" "Payload" )

shasum -a 256 "${IPA}" | tee "${IPA}.sha256"
ls -lh "${IPA}"

echo
echo "==> 完成：${IPA}"
if [[ "${NEED_EXT}" == "1" ]]; then
  echo "    包含：Payload/WTMate.app + Payload/WTMate.app/PlugIns/ShareExtension.appex"
  echo
  echo "    装法："
  echo "      TrollStore —— 直接装，不用签名"
  echo "      codesign   —— ./sign.sh （先签 appex 再签主 App，脚本已写死顺序）"
  echo "      爱思/Sideloadly —— 先确认签名后 appex 的 Bundle ID 仍是「主AppID].share」"
else
  echo "    内容：Payload/WTMate.app（无分享扩展，只有一个 bundle）"
  echo
  echo "    装法：任何自签工具直接签，不会遇到 appex 的 Bundle ID 前缀问题"
fi
