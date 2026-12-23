#!/usr/bin/env bash
# 初始化本地调试签名证书 "MiBar Local Dev"（幂等，可重复执行）。
# 作用：为本地 Debug 构建提供稳定的签名身份，避免每次重新编译都被系统视为全新的应用。
# 说明：设备 Token / BindKey 已改存应用沙盒 UserDefaults，不再依赖 Keychain ACL；该证书仅用于稳定本地调试签名。
set -euo pipefail

CERT_NAME="MiBar Local Dev"
CERT_ORG="MiBar Local Development"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

if security find-certificate -c "$CERT_NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✅ 证书 \"$CERT_NAME\" 已存在于登录钥匙串，跳过创建。"
else
  echo "🔐 正在创建自签名代码签名证书 \"$CERT_NAME\"..."
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$WORK_DIR/key.pem" -out "$WORK_DIR/cert.pem" -days 3650 \
    -subj "/CN=$CERT_NAME/O=$CERT_ORG" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:FALSE"
  openssl pkcs12 -export \
    -inkey "$WORK_DIR/key.pem" -in "$WORK_DIR/cert.pem" \
    -out "$WORK_DIR/cert.p12" -passout pass:mibar-local -name "$CERT_NAME"
  security import "$WORK_DIR/cert.p12" -k "$KEYCHAIN" -P mibar-local -T /usr/bin/codesign
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK_DIR/cert.pem"
  echo "✅ 证书已导入并设置为信任代码签名。"
fi

echo "ℹ️ 建议执行以下命令，允许 codesign 无提示访问私钥（会要求输入一次登录密码）："
echo "   security set-key-partition-list -S apple-tool:,apple:,codesign: -s -l \"$CERT_NAME\" \"$KEYCHAIN\""
echo "ℹ️ 设备 Token / BindKey 已改存应用沙盒本机存储，无需再处理旧钥匙串条目；如仍有残留旧条目可手动删除。"
