#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# 生成 Sparkle appcast.xml（单个最新版本条目）
#
# 用法:
#   ./scripts/generate-appcast.sh --version 1.5.0 --build 2 \
#       --url https://github.com/extrastu/MiBar/releases/download/v1.5.0/MiBar-1.5.0.dmg \
#       [--file dist/MiBar-1.5.0.dmg] \
#       [--sign-update /path/to/sign_update | --signature <edSignature>] \
#       [--notes-url <url>] [--output dist/appcast.xml]
#
# 说明:
#   - Sparkle 2 要求 EdDSA 签名（sparkle:edSignature），可通过 Sparkle 的
#     sign_update 工具生成，或使用 --signature 传入已有签名（测试时可用占位值）。
#   - 未提供 --version / --build 时从 Xcode 工程读取 MARKETING_VERSION 与
#     CURRENT_PROJECT_VERSION。
# ==============================================================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MiBar"
REPOSITORY="extrastu/MiBar"
OUTPUT="${PROJECT_DIR}/dist/appcast.xml"
VERSION=""
BUILD=""
DOWNLOAD_URL=""
FILE=""
SIGN_UPDATE="${SPARKLE_SIGN_UPDATE:-}"
SIGNATURE=""
LENGTH=""
NOTES_URL=""
PUB_DATE=""

usage() {
    sed -n '3,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --build) BUILD="$2"; shift 2 ;;
        --url) DOWNLOAD_URL="$2"; shift 2 ;;
        --file) FILE="$2"; shift 2 ;;
        --sign-update) SIGN_UPDATE="$2"; shift 2 ;;
        --signature) SIGNATURE="$2"; shift 2 ;;
        --length) LENGTH="$2"; shift 2 ;;
        --notes-url) NOTES_URL="$2"; shift 2 ;;
        --output) OUTPUT="$2"; shift 2 ;;
        --pub-date) PUB_DATE="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 1 ;;
    esac
done

if [[ -z "${VERSION}" ]]; then
    VERSION=$(grep -m1 'MARKETING_VERSION = ' "${PROJECT_DIR}/MiBar.xcodeproj/project.pbxproj" | sed -E 's/.*MARKETING_VERSION = ([^;]+);/\1/' | tr -d '[:space:]')
fi
if [[ -z "${BUILD}" ]]; then
    BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "${PROJECT_DIR}/MiBar.xcodeproj/project.pbxproj" | sed -E 's/.*CURRENT_PROJECT_VERSION = ([^;]+);/\1/' | tr -d '[:space:]')
fi
if [[ -z "${VERSION}" || -z "${BUILD}" ]]; then
    echo "无法确定版本号，请通过 --version 与 --build 指定。" >&2
    exit 1
fi

if [[ -z "${FILE}" ]]; then
    FILE="${PROJECT_DIR}/dist/${APP_NAME}-${VERSION}.dmg"
fi
if [[ -z "${DOWNLOAD_URL}" ]]; then
    DOWNLOAD_URL="https://github.com/${REPOSITORY}/releases/download/v${VERSION}/$(basename "${FILE}")"
fi
if [[ -z "${LENGTH}" ]]; then
    if [[ ! -f "${FILE}" ]]; then
        echo "找不到待发布的文件: ${FILE}（可用 --file 或 --length 指定）" >&2
        exit 1
    fi
    LENGTH=$(stat -f%z "${FILE}")
fi

if [[ -z "${SIGNATURE}" ]]; then
    if [[ -z "${SIGN_UPDATE}" ]]; then
        echo "缺少 EdDSA 签名：请通过 --sign-update 指定 Sparkle 的 sign_update 工具，或通过 --signature 直接传入签名。" >&2
        exit 1
    fi
    if [[ ! -x "${SIGN_UPDATE}" ]]; then
        echo "sign_update 不可执行: ${SIGN_UPDATE}" >&2
        exit 1
    fi
    SIGN_OUTPUT=$("${SIGN_UPDATE}" "${FILE}")
    SIGNATURE=$(printf '%s' "${SIGN_OUTPUT}" | sed -nE 's/.*edSignature="([^"]+)".*/\1/p' | head -n 1)
    if [[ -z "${SIGNATURE}" ]]; then
        SIGNATURE=$(printf '%s' "${SIGN_OUTPUT}" | tr -d '[:space:]')
    fi
    if [[ -z "${SIGNATURE}" ]]; then
        echo "无法从 sign_update 输出解析签名: ${SIGN_OUTPUT}" >&2
        exit 1
    fi
fi

if [[ -z "${PUB_DATE}" ]]; then
    PUB_DATE=$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')
fi

xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

ESCAPED_URL=$(xml_escape "${DOWNLOAD_URL}")
ESCAPED_VERSION=$(xml_escape "${VERSION}")
ESCAPED_BUILD=$(xml_escape "${BUILD}")
ESCAPED_SIGNATURE=$(xml_escape "${SIGNATURE}")
ESCAPED_NOTES_URL=""
if [[ -n "${NOTES_URL}" ]]; then
    ESCAPED_NOTES_URL=$(xml_escape "${NOTES_URL}")
fi

mkdir -p "$(dirname "${OUTPUT}")"
{
    cat <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>${APP_NAME} Changelog</title>
    <link>https://github.com/${REPOSITORY}/releases</link>
    <description>${APP_NAME} 更新日志</description>
    <language>zh-Hans</language>
    <item>
      <title>${APP_NAME} ${ESCAPED_VERSION}</title>
EOF
    if [[ -n "${ESCAPED_NOTES_URL}" ]]; then
        echo "      <sparkle:releaseNotesLink>${ESCAPED_NOTES_URL}</sparkle:releaseNotesLink>"
    fi
    cat <<EOF
      <pubDate>${PUB_DATE}</pubDate>
      <enclosure url="${ESCAPED_URL}" sparkle:version="${ESCAPED_BUILD}" sparkle:shortVersionString="${ESCAPED_VERSION}" length="${LENGTH}" type="application/octet-stream" sparkle:edSignature="${ESCAPED_SIGNATURE}" />
    </item>
  </channel>
</rss>
EOF
} > "${OUTPUT}"

echo "已生成 appcast: ${OUTPUT}"
echo "  版本: ${VERSION} (Build ${BUILD})"
echo "  文件: ${DOWNLOAD_URL}"
echo "  长度: ${LENGTH}"
