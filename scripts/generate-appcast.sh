#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# 生成/更新 Sparkle appcast.xml（保留历史条目，插入/更新当前版本）
#
# 用法:
#   ./scripts/generate-appcast.sh --version 2.0.0 --build 3 \
#       --url https://github.com/extrastu/MiBar/releases/download/v2.0.0/MiBar-2.0.0.dmg \
#       [--file dist/MiBar-2.0.0.dmg] \
#       [--sign-update /path/to/sign_update | --signature <edSignature>] \
#       [--notes-url <url>] [--output dist/appcast.xml]
#
# 说明:
#   - Sparkle 2 要求 EdDSA 签名（sparkle:edSignature），可通过 Sparkle 的
#     sign_update 工具生成，或使用 --signature 传入已有签名（测试时可用占位值）。
#   - 未提供 --version / --build 时从 Xcode 工程读取 MARKETING_VERSION 与
#     CURRENT_PROJECT_VERSION。
#   - 若 output 已存在，会保留其中其他版本 <item>，并替换同版本条目。
# ==============================================================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MiBar"
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    REPOSITORY="${GITHUB_REPOSITORY}"
else
    REMOTE_URL="$(git -C "${PROJECT_DIR}" remote get-url origin 2>/dev/null || true)"
    REPOSITORY="$(printf '%s' "${REMOTE_URL}" | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')"
fi
if [[ -z "${REPOSITORY}" ]]; then
    echo "✖ 无法推断 GitHub 仓库，请设置 GITHUB_REPOSITORY 或配置 origin 远程。" >&2
    exit 1
fi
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

ITEM_FILE="$(mktemp)"
{
    printf '    <item>\n'
    printf '      <title>%s %s</title>\n' "${APP_NAME}" "${ESCAPED_VERSION}"
    if [[ -n "${ESCAPED_NOTES_URL}" ]]; then
        printf '      <sparkle:releaseNotesLink>%s</sparkle:releaseNotesLink>\n' "${ESCAPED_NOTES_URL}"
    fi
    printf '      <pubDate>%s</pubDate>\n' "${PUB_DATE}"
    printf '      <enclosure url="%s" sparkle:version="%s" sparkle:shortVersionString="%s" length="%s" type="application/octet-stream" sparkle:edSignature="%s" />\n' \
        "${ESCAPED_URL}" "${ESCAPED_BUILD}" "${ESCAPED_VERSION}" "${LENGTH}" "${ESCAPED_SIGNATURE}"
    printf '    </item>\n'
} > "${ITEM_FILE}"

EXISTING_ITEMS=""
if [[ -f "${OUTPUT}" ]]; then
    # 只提取已有的 <item>…</item> 块（不包含 XML 声明与 <channel> 外壳），并跳过同版本条目。
    EXISTING_ITEMS=$(awk -v ver="${VERSION}" '
        /<item>/ { inItem = 1; buf = "" }
        inItem { buf = buf $0 "\n" }
        /<\/item>/ {
            inItem = 0
            hasAttr = index(buf, "sparkle:shortVersionString=\"" ver "\"") > 0
            hasElem = index(buf, "<sparkle:shortVersionString>" ver "</sparkle:shortVersionString>") > 0
            if (!hasAttr && !hasElem) {
                printf "%s", buf
            }
        }
    ' "${OUTPUT}")
fi

{
    cat <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>${APP_NAME} Changelog</title>
    <link>https://github.com/${REPOSITORY}/releases</link>
    <description>${APP_NAME} 更新日志</description>
    <language>zh-Hans</language>
EOF
    cat "${ITEM_FILE}"
    if [[ -n "${EXISTING_ITEMS}" ]]; then
        printf '%s\n' "${EXISTING_ITEMS}"
    fi
    cat <<EOF
  </channel>
</rss>
EOF
} > "${OUTPUT}"
rm -f "${ITEM_FILE}"

echo "已生成 appcast: ${OUTPUT}"
echo "  版本: ${VERSION} (Build ${BUILD})"
echo "  文件: ${DOWNLOAD_URL}"
echo "  长度: ${LENGTH}"
