#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# MiBar 自动签名、打包与公证脚本
#
# 包名命名规范：<AppName>-<Version>.<ext> （例如：MiBar-1.0.dmg、MiBar-1.0.zip）
#
# 用法:
#   ./scripts/package.sh [选项]
#
# 选项:
#   --profile <profile_name>     xcrun notarytool 使用的 Keychain 凭据名称 (默认从环境变量 NOTARY_PROFILE 读取)
#   --identity <identity>        代码签名证书名称 (默认自动匹配本机 Developer ID Application)
#   --skip-notarize              跳过公证步骤，仅完成编译、签名和打包
#   --format <dmg|zip|all>       打包格式 (默认: all)
#   --output <dir>               输出目录 (默认: ./dist)
#   --help                       显示帮助信息
# ==============================================================================

# 基础配置
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MiBar"
SCHEME="MiBar"
CONFIGURATION="Release"
OUTPUT_DIR="${PROJECT_DIR}/dist"
FORMAT="all"
SKIP_NOTARIZE=false
CUSTOM_IDENTITY=""
KEYCHAIN_PROFILE="${NOTARY_PROFILE:-${AC_KEYCHAIN_PROFILE:-""}}"
ALLOW_SWIFT_MACRO_SANDBOX_BYPASS="${ALLOW_SWIFT_MACRO_SANDBOX_BYPASS:-0}"

# 终端彩色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

info() { echo -e "${BLUE}${BOLD}==>${NC} ${BOLD}$*${NC}"; }
success() { echo -e "${GREEN}${BOLD}✔${NC} $*"; }
warn() { echo -e "${YELLOW}${BOLD}⚠${NC} $*"; }
error() { echo -e "${RED}${BOLD}✖${NC} $*" >&2; }

# 解析命令行参数
while [[ $# -gt 0 ]]; do
    case "$1" in
        --profile)
            KEYCHAIN_PROFILE="$2"
            shift 2
            ;;
        --identity)
            CUSTOM_IDENTITY="$2"
            shift 2
            ;;
        --skip-notarize)
            SKIP_NOTARIZE=true
            shift
            ;;
        --format)
            FORMAT="$2"
            shift 2
            ;;
        --output)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --allow-swift-macro-sandbox-bypass)
            ALLOW_SWIFT_MACRO_SANDBOX_BYPASS=1
            shift
            ;;
        --help|-h)
            echo "用法: $0 [选项]"
            echo ""
            echo "选项:"
            echo "  --profile <name>      xcrun notarytool Keychain profile 名称"
            echo "  --identity <name>     代码签名证书名称 (Developer ID Application)"
            echo "  --skip-notarize       跳过公证，仅打包与签名"
            echo "  --format <dmg|zip|all> 输出文件格式 (默认: all)"
            echo "  --output <dir>        产物输出目录 (默认: ./dist)"
            echo "  --allow-swift-macro-sandbox-bypass"
            echo "                        显式开启 Swift 宏插件 sandbox 绕过（默认关闭）"
            echo "  --help, -h            显示此帮助信息"
            exit 0
            ;;
        *)
            error "未知参数: $1"
            exit 1
            ;;
    esac
done

cd "${PROJECT_DIR}"

# 0. 检查 Xcode 命令行工具（优先尊重 DEVELOPER_DIR，避免全局 xcode-select 指向 CLT 时误拦）
DEVELOPER_PATH="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if ! command -v xcodebuild >/dev/null 2>&1 || [[ -z "${DEVELOPER_PATH}" || "${DEVELOPER_PATH}" == *CommandLineTools* ]]; then
    error "未检测到完整的 Xcode 开发环境（当前 xcode-select 指向 CommandLineTools）。"
    error "请执行: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
    error "或临时设置 DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer 后重试。"
    exit 1
fi

# 1. 查找签名证书
info "正在检查代码签名证书..."
if [[ -n "${CUSTOM_IDENTITY}" ]]; then
    SIGNING_IDENTITY="${CUSTOM_IDENTITY}"
else
    # 优先匹配 Developer ID Application 证书
    DEVELOPER_ID=$(security find-identity -v -p codesigning | grep "Developer ID Application:" | head -n 1 | sed -E 's/.*"(Developer ID Application: .*)"/\1/' || true)
    if [[ -n "${DEVELOPER_ID}" ]]; then
        SIGNING_IDENTITY="${DEVELOPER_ID}"
    else
        warn "未找到 Developer ID Application 证书，将尝试查找 Apple Development 证书..."
        SIGNING_IDENTITY=$(security find-identity -v -p codesigning | grep "Apple Development:" | head -n 1 | sed -E 's/.*"(Apple Development: .*)"/\1/' || true)
    fi
fi

if [[ -z "${SIGNING_IDENTITY}" ]]; then
    error "未找到可用的代码签名证书！请在钥匙串中配置 Developer ID Application 证书或通过 --identity 指定。"
    exit 1
fi
success "使用签名证书: ${SIGNING_IDENTITY}"

# 2. 读取版本号
info "正在读取应用版本号..."
VERSION=$(xcodebuild -project "${PROJECT_DIR}/MiBar.xcodeproj" -scheme "${SCHEME}" -configuration "${CONFIGURATION}" -destination "generic/platform=macOS" -showBuildSettings 2>/dev/null | awk -F ' = ' '$1 ~ /^[[:space:]]*MARKETING_VERSION$/ {print $2; exit}' | tr -d '[:space:]' || true)
BUILD_NUMBER=$(xcodebuild -project "${PROJECT_DIR}/MiBar.xcodeproj" -scheme "${SCHEME}" -configuration "${CONFIGURATION}" -destination "generic/platform=macOS" -showBuildSettings 2>/dev/null | awk -F ' = ' '$1 ~ /^[[:space:]]*CURRENT_PROJECT_VERSION$/ {print $2; exit}' | tr -d '[:space:]' || true)

# Guarded fallback: only when xcodebuild is unavailable; fail if project values are inconsistent.
if [[ -z "${VERSION}" || -z "${BUILD_NUMBER}" ]]; then
    warn "xcodebuild -showBuildSettings 未返回版本信息，回退到 project.pbxproj（仅在值一致时允许）..."
    VERSION_CANDIDATES=$(grep -E 'MARKETING_VERSION = ' "${PROJECT_DIR}/MiBar.xcodeproj/project.pbxproj" | sed -E 's/.*MARKETING_VERSION = ([^;]+);.*/\1/' | tr -d '[:space:]' | sort -u || true)
    BUILD_CANDIDATES=$(grep -E 'CURRENT_PROJECT_VERSION = ' "${PROJECT_DIR}/MiBar.xcodeproj/project.pbxproj" | sed -E 's/.*CURRENT_PROJECT_VERSION = ([^;]+);.*/\1/' | tr -d '[:space:]' | sort -u || true)
    if [[ "$(printf '%s\n' "${VERSION_CANDIDATES}" | sed '/^$/d' | wc -l | tr -d ' ')" != "1" || "$(printf '%s\n' "${BUILD_CANDIDATES}" | sed '/^$/d' | wc -l | tr -d ' ')" != "1" ]]; then
        error "无法可靠读取版本号：xcodebuild 不可用且 project.pbxproj 中版本/构建号不一致。"
        error "MARKETING_VERSION candidates: ${VERSION_CANDIDATES}"
        error "CURRENT_PROJECT_VERSION candidates: ${BUILD_CANDIDATES}"
        exit 1
    fi
    VERSION="${VERSION:-$(printf '%s\n' "${VERSION_CANDIDATES}" | sed -n '1p')}"
    BUILD_NUMBER="${BUILD_NUMBER:-$(printf '%s\n' "${BUILD_CANDIDATES}" | sed -n '1p')}"
fi

PACKAGE_BASENAME="${APP_NAME}-${VERSION}"
success "应用名称: ${APP_NAME}, 版本: ${VERSION} (Build ${BUILD_NUMBER})"
success "安装包文件名基础: ${PACKAGE_BASENAME}"

# 3. 创建临时工作区与输出目录
BUILD_DIR="${PROJECT_DIR}/build"
ARCHIVE_PATH="${BUILD_DIR}/${APP_NAME}.xcarchive"
APP_EXPORT_DIR="${BUILD_DIR}/export"
mkdir -p "${BUILD_DIR}" "${APP_EXPORT_DIR}" "${OUTPUT_DIR}"

# 4. 编译 Archive
info "正在编译并生成 Archive..."
BUILD_LOG="${BUILD_DIR}/archive.log"
XCODEBUILD_ARGS=(
    clean archive
    -project "${PROJECT_DIR}/MiBar.xcodeproj"
    -scheme "${SCHEME}"
    -configuration "${CONFIGURATION}"
    -destination "generic/platform=macOS"
    -archivePath "${ARCHIVE_PATH}"
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGN_IDENTITY=""
)
if [[ "${ALLOW_SWIFT_MACRO_SANDBOX_BYPASS}" == "1" ]]; then
    warn "已显式开启 Swift 宏插件 sandbox 绕过（-disable-sandbox）。仅在受信任的本地构建环境使用。"
    XCODEBUILD_ARGS+=(OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox')
fi

set +e
if command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "${XCODEBUILD_ARGS[@]}" 2>&1 | tee "${BUILD_LOG}" | xcbeautify
    BUILD_STATUS=${PIPESTATUS[0]}
else
    xcodebuild "${XCODEBUILD_ARGS[@]}" 2>&1 | tee "${BUILD_LOG}"
    BUILD_STATUS=${PIPESTATUS[0]}
fi
set -e

if [[ ${BUILD_STATUS} -ne 0 || ! -d "${ARCHIVE_PATH}" ]]; then
    error "Archive 构建失败（退出码 ${BUILD_STATUS}），未生成 ${ARCHIVE_PATH}"
    error "构建日志: ${BUILD_LOG}"
    exit 1
fi
success "Archive 生成成功: ${ARCHIVE_PATH}"

# 5. 导出 App 并自底向上签名（不依赖 --deep，确保主 App 与扩展各自携带 entitlements）
info "正在导出并进行 Hardened Runtime 代码签名..."
rm -rf "${APP_EXPORT_DIR}/${APP_NAME}.app"
cp -R "${ARCHIVE_PATH}/Products/Applications/${APP_NAME}.app" "${APP_EXPORT_DIR}/"
APP_PATH="${APP_EXPORT_DIR}/${APP_NAME}.app"

WIDGET_APPEX="${APP_PATH}/Contents/PlugIns/${APP_NAME}Widget.appex"
MAIN_ENTITLEMENTS="${PROJECT_DIR}/Config/MiBar.entitlements"
WIDGET_ENTITLEMENTS="${PROJECT_DIR}/Config/MiBarWidget.entitlements"
if [[ ! -d "${WIDGET_APPEX}" ]]; then
    error "导出产物中缺少 ${APP_NAME}Widget.appex：${WIDGET_APPEX}"
    exit 1
fi
if [[ ! -f "${MAIN_ENTITLEMENTS}" || ! -f "${WIDGET_ENTITLEMENTS}" ]]; then
    error "缺少签名 entitlements 文件（Config/MiBar.entitlements / Config/MiBarWidget.entitlements）"
    exit 1
fi

# 非 Developer ID 证书（如本地自签名）使用 --timestamp=none，避免依赖 Apple 时间戳服务。
if [[ "${SIGNING_IDENTITY}" == *"Developer ID Application"* ]]; then
    TIMESTAMP_FLAG="--timestamp"
else
    TIMESTAMP_FLAG="--timestamp=none"
fi

sign_bundle() {
    local target="$1"
    local entitlements="${2:-}"
    local sign_args=(--force --options runtime "${TIMESTAMP_FLAG}" --sign "${SIGNING_IDENTITY}")
    if [[ -n "${entitlements}" ]]; then
        sign_args+=(--entitlements "${entitlements}")
    fi
    codesign "${sign_args[@]}" "${target}"
}

# 5.1 先签名所有内嵌动态库/Frameworks（若后续引入第三方框架）。
while IFS= read -r -d '' nested; do
    sign_bundle "${nested}"
done < <(find "${APP_PATH}/Contents/Frameworks" "${WIDGET_APPEX}/Contents/Frameworks" \
    -maxdepth 1 -mindepth 1 -print0 2>/dev/null || true)

# 5.2 签名内嵌扩展（使用 Widget 自己的 entitlements）。
sign_bundle "${WIDGET_APPEX}" "${WIDGET_ENTITLEMENTS}"

# 5.3 最后签名主 App（使用主 App 的 entitlements）。
sign_bundle "${APP_PATH}" "${MAIN_ENTITLEMENTS}"

info "正在验证应用代码签名与 entitlements..."
codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

verify_entitlements() {
    local bundle="$1"
    local label="$2"
    shift 2
    local plist="${BUILD_DIR}/entitlements-${label}.plist"
    codesign -d --entitlements :- "${bundle}" > "${plist}" 2>/dev/null || true
    if [[ ! -s "${plist}" ]] || ! grep -q '<key>' "${plist}"; then
        error "${label} 签名未携带任何 entitlements：${bundle}"
        exit 1
    fi
    local key
    for key in "$@"; do
        if ! /usr/libexec/PlistBuddy -c "Print :${key}" "${plist}" >/dev/null 2>&1; then
            error "${label} 缺少必需的 entitlement：${key}"
            exit 1
        fi
    done
    if [[ "$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" "${plist}" 2>/dev/null || true)" != "true" ]]; then
        error "${label} 的 app-sandbox entitlement 未启用"
        exit 1
    fi
}

verify_entitlements "${APP_PATH}" "main" \
    com.apple.security.app-sandbox \
    com.apple.security.device.bluetooth \
    com.apple.security.files.user-selected.read-write \
    com.apple.security.network.client \
    com.apple.security.network.server \
    com.apple.security.temporary-exception.shared-preference.read-write
verify_entitlements "${WIDGET_APPEX}" "widget" \
    com.apple.security.app-sandbox \
    com.apple.security.temporary-exception.shared-preference.read-write
success "代码签名与 entitlements 验证通过！"

# 6. 生成打包文件 (DMG / ZIP)
ZIP_FILE="${OUTPUT_DIR}/${PACKAGE_BASENAME}.zip"
DMG_FILE="${OUTPUT_DIR}/${PACKAGE_BASENAME}.dmg"

create_dmg() {
    local target_dmg="$1"
    local source_app="$2"
    local temp_dmg_dir="${BUILD_DIR}/dmg_temp"
    
    info "正在制作 DMG 安装镜像 (${target_dmg##*/})..."
    rm -rf "${temp_dmg_dir}" "${target_dmg}"
    mkdir -p "${temp_dmg_dir}"
    
    # 复制 App 与 Applications 软链接
    cp -R "${source_app}" "${temp_dmg_dir}/"
    ln -s /Applications "${temp_dmg_dir}/Applications"
    
    # 创建 DMG
    hdiutil create -volname "${APP_NAME}" \
        -srcfolder "${temp_dmg_dir}" \
        -ov -format UDZO \
        "${target_dmg}" >/dev/null
        
    rm -rf "${temp_dmg_dir}"
    
    # 对 DMG 签名
    if [[ "${SIGNING_IDENTITY}" == *"Developer ID Application"* ]]; then
        codesign --force --sign "${SIGNING_IDENTITY}" --timestamp "${target_dmg}"
    fi
    success "DMG 创建完成: ${target_dmg}"
}

create_zip() {
    local target_zip="$1"
    local source_app="$2"
    
    info "正在制作 ZIP 压缩包 (${target_zip##*/})..."
    rm -f "${target_zip}"
    ditto -c -k --sequesterRsrc --keepParent "${source_app}" "${target_zip}"
    success "ZIP 创建完成: ${target_zip}"
}

# 7. 公证流程
if [[ "${SKIP_NOTARIZE}" == false ]]; then
    if [[ "${SIGNING_IDENTITY}" != *"Developer ID Application"* ]]; then
        warn "当前签名证书不是 Developer ID Application，Apple 公证服务仅支持 Developer ID 证书。将跳过公证。"
        SKIP_NOTARIZE=true
    elif [[ -z "${KEYCHAIN_PROFILE}" ]]; then
        warn "未检测到 NOTARY_PROFILE 环境变量，也未提供 --profile 参数。"
        warn "如果需要公证，请先执行: xcrun notarytool store-credentials \"notary-profile\" --apple-id <AppleID> --team-id <TeamID>"
        warn "然后使用: ./scripts/package.sh --profile \"notary-profile\""
        warn "本次将跳过公证步骤。"
        SKIP_NOTARIZE=true
    fi
fi

if [[ "${SKIP_NOTARIZE}" == false ]]; then
    info "正在打包公证文件..."
    NOTARY_SUBMIT_ZIP="${BUILD_DIR}/${PACKAGE_BASENAME}-notarize.zip"
    ditto -c -k --sequesterRsrc --keepParent "${APP_PATH}" "${NOTARY_SUBMIT_ZIP}"

    info "正在向 Apple Notary Service 提交公证请求 (profile: ${KEYCHAIN_PROFILE})..."
    xcrun notarytool submit "${NOTARY_SUBMIT_ZIP}" \
        --keychain-profile "${KEYCHAIN_PROFILE}" \
        --wait

    success "公证成功！正在对 App 进行票据装订 (Staple)..."
    xcrun stapler staple "${APP_PATH}"

    info "验证 App Gatekeeper 评估状态..."
    if ! spctl -a -vvv -t exec "${APP_PATH}"; then
        error "App Gatekeeper 校验失败（已公证流程不应产出来源不明的 App）。"
        exit 1
    fi
fi

# 8. 生成最终发布产物
info "正在生成最终分发包..."
if [[ "${FORMAT}" == "dmg" || "${FORMAT}" == "all" ]]; then
    create_dmg "${DMG_FILE}" "${APP_PATH}"
    if [[ "${SKIP_NOTARIZE}" == false ]]; then
        info "正在向 Apple Notary Service 提交 DMG 公证请求 (profile: ${KEYCHAIN_PROFILE})..."
        xcrun notarytool submit "${DMG_FILE}" \
            --keychain-profile "${KEYCHAIN_PROFILE}" \
            --wait
        info "正在为 DMG 装订公证票据..."
        if ! xcrun stapler staple "${DMG_FILE}"; then
            error "DMG 票据装订失败（已公证流程不应产出未装订 DMG）。"
            exit 1
        fi
        if ! spctl -a -t open --context context:primary-signature -vvv "${DMG_FILE}"; then
            error "DMG Gatekeeper 校验失败（已公证流程不应产出来源不明的 DMG）。"
            exit 1
        fi
        success "DMG 公证与票据装订完成"
    fi
fi

if [[ "${FORMAT}" == "zip" || "${FORMAT}" == "all" ]]; then
    create_zip "${ZIP_FILE}" "${APP_PATH}"
fi

# 8.1 生成 SHA256 校验文件（<文件名>.sha256，便于 Homebrew Cask 与发布校验）
if [[ -f "${DMG_FILE}" ]]; then
    (cd "${OUTPUT_DIR}" && shasum -a 256 "$(basename "${DMG_FILE}")" > "$(basename "${DMG_FILE}").sha256")
fi
if [[ -f "${ZIP_FILE}" ]]; then
    (cd "${OUTPUT_DIR}" && shasum -a 256 "$(basename "${ZIP_FILE}")" > "$(basename "${ZIP_FILE}").sha256")
fi

# 9. 输出结果摘要
echo ""
echo -e "${CYAN}${BOLD}======================================================${NC}"
echo -e "${GREEN}${BOLD}🎉 MiBar 打包完成！${NC}"
echo -e "${CYAN}${BOLD}======================================================${NC}"
echo -e "产物目录: ${BOLD}${OUTPUT_DIR}${NC}"
echo ""

if [[ -f "${DMG_FILE}" ]]; then
    DMG_SIZE=$(ls -lh "${DMG_FILE}" | awk '{print $5}')
    DMG_SHA=$(shasum -a 256 "${DMG_FILE}" | awk '{print $1}')
    echo -e "📦 ${BOLD}DMG 安装包:${NC} ${DMG_FILE##*/}"
    echo -e "   路径: ${DMG_FILE}"
    echo -e "   大小: ${DMG_SIZE}"
    echo -e "   SHA256: ${DMG_SHA}"
    echo -e "   校验文件: ${DMG_FILE}.sha256"
    echo ""
fi

if [[ -f "${ZIP_FILE}" ]]; then
    ZIP_SIZE=$(ls -lh "${ZIP_FILE}" | awk '{print $5}')
    ZIP_SHA=$(shasum -a 256 "${ZIP_FILE}" | awk '{print $1}')
    echo -e "📦 ${BOLD}ZIP 压缩包:${NC} ${ZIP_FILE##*/}"
    echo -e "   路径: ${ZIP_FILE}"
    echo -e "   大小: ${ZIP_SIZE}"
    echo -e "   SHA256: ${ZIP_SHA}"
    echo -e "   校验文件: ${ZIP_FILE}.sha256"
    echo ""
fi

echo -e "公证状态: $( [[ "${SKIP_NOTARIZE}" == false ]] && echo -e "${GREEN}已公证并装订票据${NC}" || echo -e "${YELLOW}已跳过公证${NC}" )"
echo -e "${CYAN}${BOLD}======================================================${NC}"
