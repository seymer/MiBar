#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# MiBar 无公证发布脚本（适用于未购买 Apple Developer Program 的场景）
#
# 与 scripts/release.sh 的差异：
#   - 不做 Apple 公证，默认使用 ad-hoc 签名（--identity "-"），也支持传入本地证书
#   - 始终向 package.sh 传 --skip-notarize 与 --allow-swift-macro-sandbox-bypass
#   - 生成 Release notes 时自动附加「未公证版本首次打开说明」
#
# 流程：校验工作区与远程同步 → 运行核心测试 → 调用 package.sh 打包/签名
#       → 生成 SHA256 与 Sparkle appcast（可选）→ 通过 gh 创建 GitHub Release。
#
# 前置条件：
#   - 已安装并登录 GitHub CLI（gh auth login）
#   - Sparkle appcast 需要 Sparkle 的 sign_update 工具（SPARKLE_SIGN_UPDATE 或 PATH）
#
# 用法:
#   ./scripts/release-local.sh [--identity <name>] [--skip-tests] [--no-appcast]
#                              [--notes-file <file>] [--dry-run]
# ==============================================================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MiBar"
REPOSITORY="${GITHUB_REPOSITORY:-}"
SIGN_IDENTITY="-"
SKIP_TESTS=false
SKIP_APPCAST=false
NOTES_FILE=""
DRY_RUN=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --identity) SIGN_IDENTITY="$2"; shift 2 ;;
        --skip-tests) SKIP_TESTS=true; shift ;;
        --no-appcast) SKIP_APPCAST=true; shift ;;
        --notes-file) NOTES_FILE="$2"; shift 2 ;;
        --dry-run) DRY_RUN=true; shift ;;
        -h|--help) sed -n '3,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 1 ;;
    esac
done

cd "${PROJECT_DIR}"

if [[ -z "${REPOSITORY}" ]]; then
    REMOTE_URL=$(git config --get remote.origin.url 2>/dev/null || true)
    if [[ "${REMOTE_URL}" =~ github\.com[:/]([^/]+/[^/]+?)(\.git)?$ ]]; then
        REPOSITORY="${BASH_REMATCH[1]}"
    fi
fi
if [[ -z "${REPOSITORY}" ]]; then
    echo "✖ 无法从 GITHUB_REPOSITORY 或 origin 远程地址推断 GitHub 仓库（owner/repo），请设置 GITHUB_REPOSITORY。" >&2
    exit 1
fi

VERSION=$(grep -m1 'MARKETING_VERSION = ' MiBar.xcodeproj/project.pbxproj | sed -E 's/.*MARKETING_VERSION = ([^;]+);/\1/' | tr -d '[:space:]')
BUILD_NUMBER=$(grep -m1 'CURRENT_PROJECT_VERSION = ' MiBar.xcodeproj/project.pbxproj | sed -E 's/.*CURRENT_PROJECT_VERSION = ([^;]+);/\1/' | tr -d '[:space:]')
TAG="v${VERSION}"
PACKAGE_BASENAME="${APP_NAME}-${VERSION}"
DMG_FILE="dist/${PACKAGE_BASENAME}.dmg"
ZIP_FILE="dist/${PACKAGE_BASENAME}.zip"
APPCAST_FILE="dist/appcast.xml"

echo "==> 准备无公证发布 ${APP_NAME} ${VERSION} (Build ${BUILD_NUMBER})，标签 ${TAG}，签名身份 ${SIGN_IDENTITY}"

extract_changelog_section() {
    local version="$1"
    local changelog="$2"
    awk -v ver="$version" '
        BEGIN { found=0 }
        index($0, "## [" ver "]") == 1 { found=1; print; next }
        found && index($0, "## [") == 1 { exit }
        found { print }
    ' "$changelog"
}

# 1. 校验工作区、远程同步与 changelog
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "✖ 工作区存在未提交改动，请先提交后再发布。" >&2
    git status --short --untracked-files=no >&2
    exit 1
fi
UPSTREAM=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)
if [[ -z "${UPSTREAM}" ]]; then
    echo "✖ 当前分支未设置远程跟踪分支，无法确认提交已推送。" >&2
    exit 1
fi
if [[ "$(git rev-parse HEAD)" != "$(git rev-parse "${UPSTREAM}")" ]]; then
    echo "✖ 当前提交尚未推送到 ${UPSTREAM}，请先 git push 后再发布。" >&2
    exit 1
fi
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null 2>&1; then
    echo "✖ 本地已存在标签 ${TAG}，请先更新版本号（MARKETING_VERSION / CURRENT_PROJECT_VERSION）。" >&2
    exit 1
fi
if git ls-remote --exit-code --tags origin "refs/tags/${TAG}" >/dev/null 2>&1; then
    echo "✖ 远程已存在标签 ${TAG}，请先更新版本号。" >&2
    exit 1
fi

CHANGELOG_SECTION=""
if ! grep -Eq "^## \[${VERSION}\]" CHANGELOG.md; then
    echo "✖ CHANGELOG.md 缺少当前版本章节：## [${VERSION}] - YYYY-MM-DD" >&2
    echo "  请先将 [Unreleased] 冻结为 ${VERSION} 再发布。" >&2
    exit 1
fi
CHANGELOG_SECTION=$(extract_changelog_section "${VERSION}" CHANGELOG.md)
if [[ -z "${CHANGELOG_SECTION}" ]]; then
    echo "✖ 未能从 CHANGELOG.md 提取版本 ${VERSION} 的发布说明。" >&2
    exit 1
fi
RELEASE_NOTES_FILE=""
if [[ -z "${NOTES_FILE}" ]]; then
    RELEASE_NOTES_FILE="${PROJECT_DIR}/dist/release-notes-${VERSION}.md"
fi

# 2. 核心测试
if [[ "${SKIP_TESTS}" == false ]]; then
    echo "==> 运行核心逻辑测试..."
    ./scripts/run-tests.sh
fi

# 3. 打包（无公证 / 默认 ad-hoc 签名）
PACKAGE_ARGS=(
    --format all
    --skip-notarize
    --identity "${SIGN_IDENTITY}"
    --allow-swift-macro-sandbox-bypass
)
if [[ "${DRY_RUN}" == true ]]; then
    echo "[dry-run] ./scripts/package.sh ${PACKAGE_ARGS[*]}"
else
    ./scripts/package.sh "${PACKAGE_ARGS[@]}"
fi

if [[ "${DRY_RUN}" == false ]]; then
    if [[ ! -f "${DMG_FILE}" || ! -f "${ZIP_FILE}" ]]; then
        echo "✖ 打包产物缺失：${DMG_FILE} / ${ZIP_FILE}" >&2
        exit 1
    fi
fi

# 4. 生成 Sparkle appcast（可选）
APPCAST_READY=false
APPCAST_PLANNED=false
if [[ "${SKIP_APPCAST}" == false ]]; then
    SIGN_TOOL="${SPARKLE_SIGN_UPDATE:-$(command -v sign_update 2>/dev/null || true)}"
    if [[ -n "${SIGN_TOOL}" && -x "${SIGN_TOOL}" ]]; then
        APPCAST_ARGS=(
            --version "${VERSION}"
            --build "${BUILD_NUMBER}"
            --file "${DMG_FILE}"
            --url "https://github.com/${REPOSITORY}/releases/download/${TAG}/$(basename "${DMG_FILE}")"
            --sign-update "${SIGN_TOOL}"
            --output "${APPCAST_FILE}"
        )
        if [[ "${DRY_RUN}" == true ]]; then
            echo "[dry-run] ./scripts/generate-appcast.sh ${APPCAST_ARGS[*]}"
            APPCAST_PLANNED=true
        else
            ./scripts/generate-appcast.sh "${APPCAST_ARGS[@]}"
            if [[ ! -f "${APPCAST_FILE}" ]]; then
                echo "✖ appcast 生成脚本未产出预期文件：${APPCAST_FILE}" >&2
                exit 1
            fi
            APPCAST_READY=true
        fi
    else
        echo "⚠ 未找到 Sparkle sign_update，跳过 appcast 生成（可设置 SPARKLE_SIGN_UPDATE 后手动运行 scripts/generate-appcast.sh）。"
    fi
fi

# 5. 创建 GitHub Release
PLANNED_ASSETS=("${DMG_FILE}" "${DMG_FILE}.sha256" "${ZIP_FILE}" "${ZIP_FILE}.sha256")
if [[ "${APPCAST_READY}" == true || "${APPCAST_PLANNED}" == true ]]; then
    PLANNED_ASSETS+=("${APPCAST_FILE}")
fi
ASSETS=()
for asset in "${PLANNED_ASSETS[@]}"; do
    if [[ -f "${asset}" ]]; then
        ASSETS+=("${asset}")
    elif [[ "${DRY_RUN}" == false ]]; then
        echo "✖ 发布资产缺失：${asset}" >&2
        exit 1
    fi
done
if [[ "${DRY_RUN}" == true ]]; then
    echo "[dry-run] 发布时将上传的资产：${PLANNED_ASSETS[*]}"
    echo "[dry-run] 当前已存在可上传的资产：${ASSETS[*]:-（无）}"
fi
RELEASE_ARGS=(release create "${TAG}")
if [[ ${#ASSETS[@]} -gt 0 ]]; then
    RELEASE_ARGS+=("${ASSETS[@]}")
fi
RELEASE_ARGS+=(--title "${APP_NAME} ${VERSION}" --target "$(git rev-parse HEAD)")
if [[ -n "${NOTES_FILE}" ]]; then
    if [[ ! -f "${NOTES_FILE}" ]]; then
        echo "✖ 指定的发布说明文件不存在：${NOTES_FILE}" >&2
        exit 1
    fi
    RELEASE_ARGS+=(--notes-file "${NOTES_FILE}")
elif [[ "${DRY_RUN}" == true ]]; then
    echo "[dry-run] 将使用 CHANGELOG.md 中的 ${VERSION} 章节生成 Release notes（并附加未公证打开说明）: ${RELEASE_NOTES_FILE}"
    RELEASE_ARGS+=(--notes-file "${RELEASE_NOTES_FILE}")
else
    mkdir -p "${PROJECT_DIR}/dist"
    {
        printf '%s\n' "${CHANGELOG_SECTION}"
        cat <<'EOF'

---

> ⚠️ 本版本未经过 Apple 公证（ad-hoc 签名）。首次打开若提示「无法验证开发者」：
> 1. 在「应用程序」中右键 MiBar → 打开，再确认打开；或
> 2. 在终端执行：`xattr -dr com.apple.quarantine /Applications/MiBar.app`
EOF
    } > "${RELEASE_NOTES_FILE}"
    echo "==> 使用 CHANGELOG.md 中的 ${VERSION} 章节作为 Release notes（已附加未公证说明）: ${RELEASE_NOTES_FILE}"
    RELEASE_ARGS+=(--notes-file "${RELEASE_NOTES_FILE}")
fi

if [[ "${DRY_RUN}" == true ]]; then
    echo "[dry-run] gh ${RELEASE_ARGS[*]}"
    exit 0
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "✖ 未安装 GitHub CLI（gh），无法创建 Release。请安装后执行 gh auth login。" >&2
    exit 1
fi

echo "==> 创建 GitHub Release ${TAG}..."
gh "${RELEASE_ARGS[@]}"

echo ""
echo "✔ 无公证发布完成：https://github.com/${REPOSITORY}/releases/tag/${TAG}"
echo "⚠ 发布说明已包含未公证版本首次打开指引；请同时确认 README 的安装说明。"
if [[ -f "${DMG_FILE}.sha256" ]]; then
    echo "Homebrew Cask 需要填写："
    echo "  version \"${VERSION}\""
    echo "  sha256 \"$(awk '{print $1}' "${DMG_FILE}.sha256")\""
fi
