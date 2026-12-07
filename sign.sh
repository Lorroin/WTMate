#!/usr/bin/env bash
#
# WTMate · 手动签名辅助
#
# 只做三件机械活，证书和 profile 都是你自己的：
#   1. 解包 ipa
#   2. 按「由内到外」的正确顺序签名（framework/dylib → appex → 主 App）
#   3. 校验并重新打包
#
# 用法：
#   ./sign.sh "iPhone Distribution: Your Company Co., Ltd." ~/WTMate.mobileprovision
#   CERT_NAME="..." PROFILE="..." ./sign.sh
#   ./sign.sh                     # 不带参数时列出本机可用的签名身份
#
# 环境变量：
#   IPA   默认 build/WTMate-unsigned.ipa
#   OUT   默认 build/WTMate-signed.ipa
#
set -euo pipefail

IPA="${IPA:-build/WTMate-unsigned.ipa}"
OUT="${OUT:-build/WTMate-signed.ipa}"
CERT="${1:-${CERT_NAME:-}}"
PROFILE="${2:-${PROFILE:-}}"
WORK="build/sign-work"

# ---------- 0. 没给证书就列出来 ----------
if [[ -z "${CERT}" ]]; then
  echo "本机可用的代码签名身份："
  echo
  security find-identity -v -p codesigning || true
  echo
  echo "用法： ./sign.sh \"证书名\" [profile.mobileprovision]"
  exit 0
fi

[[ -f "${IPA}" ]] || { echo "找不到 ${IPA}，先跑 ./build.sh"; exit 1; }

if ! security find-identity -v -p codesigning | grep -qF "${CERT}"; then
  echo "钥匙串里没有这个身份：${CERT}"
  echo
  security find-identity -v -p codesigning || true
  exit 1
fi

# ---------- 1. 解包 ----------
echo "==> 解包 ${IPA}"
rm -rf "${WORK}"
mkdir -p "${WORK}"
unzip -q "${IPA}" -d "${WORK}"

APP="${WORK}/Payload/WTMate.app"
[[ -d "${APP}" ]] || { echo "ipa 结构不对，找不到 Payload/WTMate.app"; exit 1; }

# ---------- 2. entitlements ----------
# 手动签名最稳的做法：从你的 provisioning profile 里把 Entitlements 原样取出来。
# 不带 entitlements 也能装，但 application-identifier / keychain-access-groups 缺失时
# 部分系统接口会拒服。
ENT=""
if [[ -n "${PROFILE}" ]]; then
  [[ -f "${PROFILE}" ]] || { echo "找不到 profile：${PROFILE}"; exit 1; }
  echo "==> 从 profile 提取 entitlements"
  security cms -D -i "${PROFILE}" > "${WORK}/profile.plist"
  /usr/libexec/PlistBuddy -x -c 'Print :Entitlements' "${WORK}/profile.plist" > "${WORK}/ent.plist"
  ENT="${WORK}/ent.plist"
  echo "--- entitlements ---"
  cat "${ENT}"
  echo "--------------------"
else
  echo "==> 未提供 profile，将不带 entitlements 签名（能装，但缺少 application-identifier）"
fi

# ---------- 3. 签名 ----------
sign_item() {
  local target="$1"
  echo "  sign  ${target#${WORK}/}"
  if [[ -n "${ENT}" ]]; then
    codesign -f -s "${CERT}" --timestamp=none --entitlements "${ENT}" "${target}"
  else
    codesign -f -s "${CERT}" --timestamp=none "${target}"
  fi
}

# 注意：绝不能用 --deep 来「签」，--deep 只在校验时用。
# 顺序必须由内到外，否则内层签名会被外层覆盖，装上去扩展直接崩。

echo "==> 签名 framework / dylib"
while IFS= read -r -d '' item; do
  sign_item "${item}"
done < <(find "${APP}" \( -name "*.framework" -o -name "*.dylib" \) -print0)

echo "==> 签名 app extension"
while IFS= read -r -d '' item; do
  sign_item "${item}"
done < <(find "${APP}" -name "*.appex" -print0)

echo "==> 签名主 App"
sign_item "${APP}"

# ---------- 4. 校验 ----------
echo "==> 校验"
codesign --verify --deep --strict --verbose=2 "${APP}"
echo
echo "--- 生效的 entitlements ---"
codesign -d --entitlements :- "${APP}" 2>/dev/null || true
echo "---------------------------"

# ---------- 5. 重新打包 ----------
echo "==> 重新打包"
mkdir -p "$(dirname "${OUT}")"
# 转成绝对路径：下面要在 subshell 里 cd 到解包目录，相对路径会失效
OUT_DIR="$(cd "$(dirname "${OUT}")" && pwd)"
OUT_ABS="${OUT_DIR}/$(basename "${OUT}")"

rm -f "${OUT_ABS}"
( cd "${WORK}" && zip -qry "${OUT_ABS}" Payload )

shasum -a 256 "${OUT_ABS}" | tee "${OUT_ABS}.sha256"
ls -lh "${OUT_ABS}"

echo
echo "==> 完成：${OUT_ABS}"
echo "    Payload/WTMate.app                                已签"
echo "    Payload/WTMate.app/PlugIns/ShareExtension.appex   已签"
