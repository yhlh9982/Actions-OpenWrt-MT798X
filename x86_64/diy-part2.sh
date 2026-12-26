#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
#

echo "=========================================="
echo "执行自定义优化脚本 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# libxcrypt 专项救治 (极致精简版)
# ---------------------------------------------------------
XCRYPT_MK="feeds/packages/libs/libxcrypt/Makefile"
if [ -f "$XCRYPT_MK" ]; then
    echo ">>> 正在硬化 libxcrypt 编译参数..."
    
    # 1. 强制禁用 werror (兼容多种等号写法)
    # 作用：防止编译器因为一些琐碎的警告而罢工
    sed -i 's/CONFIGURE_ARGS[ \t]*+=[ \t]*/&--disable-werror /' "$XCRYPT_MK"

    # 2. 注入 -fcommon (核心修复)
    # 作用：解决 gen-des-tables.o 报错的真凶（允许多重定义变量）
    # 使用 TARGET_CFLAGS 注入，如果还报 host 错，我们会同时注入给 HOST_CFLAGS
    sed -i 's/TARGET_CFLAGS[ \t]*+=[ \t]*/&-fcommon /' "$XCRYPT_MK"
    
    # 3. 额外保险：针对宿主机编译工具的补丁
    # 因为 gen-des-tables 是在你的电脑上跑的，有时候需要这一行
    # sed -i 's/HOST_CFLAGS[ \t]*+=[ \t]*/&-fcommon /' "$XCRYPT_MK" 2>/dev/null || true

    echo "✅ libxcrypt 参数注入完成。"
fi

# 5.1 Tailscale -> VPN 
TS_DIR=$(find feeds package -type d -name "luci-app-tailscale-community" 2>/dev/null | head -n 1)

if [ -n "$TS_DIR" ]; then
    echo ">>> 发现 Tailscale 插件目录: $TS_DIR"
    # 1. 替换菜单路径定义
    find "$TS_DIR" -type f -name "*.json" -exec sed -i 's|admin/services/tailscale|admin/vpn/tailscale|g' {} +
    # 2. 替换父级分类定义
    find "$TS_DIR" -type f -name "*.json" -exec sed -i 's/"parent": "luci.services"/"parent": "luci.vpn"/g' {} +
    echo "✅ Tailscale 菜单已移动到 VPN"
else
    # 备用逻辑：如果 feed 名改了，全盘搜索 package/feeds 内部
    TS_FILES=$(grep -rl "admin/services/tailscale" package/feeds 2>/dev/null)
    if [ -n "$TS_FILES" ]; then
        echo "$TS_FILES" | xargs sed -i 's|admin/services/tailscale|admin/vpn/tailscale|g'
        echo "$TS_FILES" | xargs sed -i 's/"parent": "luci.services"/"parent": "luci.vpn"/g'
        echo "✅ Tailscale 菜单(全盘搜索模式)已移动"
    fi
fi

# 5.2 KSMBD -> NAS (只在 ksmbd 目录下改)
# 自动定位 ksmbd 插件的物理目录，通常在 feeds/luci 下
KSMBD_DIR=$(find feeds/luci -type d -name "luci-app-ksmbd" | head -n 1)
if [ -n "$KSMBD_DIR" ]; then
    find "$KSMBD_DIR" -type f -exec sed -i 's|admin/services/ksmbd|admin/nas/ksmbd|g' {} +
    find "$KSMBD_DIR" -type f -exec sed -i 's/"parent": "luci.services"/"parent": "luci.nas"/g' {} +
    echo "✅ KSMBD 菜单已移动"
fi

# 5.3 OpenList2 -> NAS (自动定位并精准修改)
OPENLIST2_DIR=$(find feeds package -type d -name "luci-app-openlist2" | head -n 1)
if [ -n "$OPENLIST2_DIR" ]; then
    # 修改菜单路径：从 services 变更为 nas
    find "$OPENLIST2_DIR" -type f -exec sed -i 's|admin/services/openlist2|admin/nas/openlist2|g' {} +
    # 修改 JSON 父级定义 (如果存在 parent 字段)
    find "$OPENLIST2_DIR" -type f -exec sed -i 's/"parent": "luci.services"/"parent": "luci.nas"/g' {} +
    echo "✅ OpenList2 菜单已移动到 NAS"
fi

# 修复Rust本地编译LLVM
RUST_FILE="feeds/packages/lang/rust/Makefile"

if [ -f "$RUST_FILE" ]; then
  sed -i 's/download-ci-llvm=true/download-ci-llvm=false/g' "$RUST_FILE"
  echo "✅ Rust 已设置为本地编译 LLVM"
else
  RUST_FILE=$(find feeds/ -type f -name "Makefile" -path "*/lang/rust/*" | head -1)
  if [ -n "$RUST_FILE" ]; then
    sed -i 's/download-ci-llvm=true/download-ci-llvm=false/g' "$RUST_FILE"
    echo "✅ Rust 已设置为本地编译 LLVM (路径: $RUST_FILE)"
  else
    echo "⚠️ 未找到 Rust Makefile，跳过"
  fi
fi

# 禁用 vlmcsd
sed -i '/CONFIG_PACKAGE_vlmcsd/d' .config
sed -i '/CONFIG_PACKAGE_luci-app-vlmcsd/d' .config
echo '# CONFIG_PACKAGE_vlmcsd is not set' >> .config
echo '# CONFIG_PACKAGE_luci-app-vlmcsd is not set' >> .config

# 修改默认 IP (192.168.30.1)
sed -i 's/192.168.1.1/192.168.30.1/g' package/base-files/files/bin/config_generate

# ---------------------------------------------------------
# 内核版本查看
# ---------------------------------------------------------

KMAKE="target/linux/x86/Makefile"

echo "=========================================="
echo ">>> 内核配置检查 ($KMAKE)"
echo "=========================================="
grep -nE '^KERNEL_(TESTING_)?PATCHVER' "$KMAKE" || true

# 判断实际生效的是哪个（和 include/kernel-version.mk 的规则一致）
if grep -q '^CONFIG_TESTING_KERNEL=y' .config 2>/dev/null; then
    KVER=$(sed -nE 's/^KERNEL_TESTING_PATCHVER[[:space:]]*:?=[[:space:]]*//p' "$KMAKE")
    KMODE="testing"
else
    KVER=$(sed -nE 's/^KERNEL_PATCHVER[[:space:]]*:?=[[:space:]]*//p' "$KMAKE")
    KMODE="default"
fi

echo ">>> 生效 KERNEL_PATCHVER = ${KVER:-<读取失败>}  (来源: $KMODE)"
echo "::notice title=Kernel::KERNEL_PATCHVER=${KVER} ($KMODE)"

# 如果存在 include/kernel-<ver>，顺便把具体 Linux 版本号打出来
if [ -n "$KVER" ] && [ -f "include/kernel-$KVER" ]; then
    LVER=$(sed -nE 's/^LINUX_VERSION-[^[:space:]]+[[:space:]]*=[[:space:]]*//p' "include/kernel-$KVER" | head -n1)
    echo ">>> Linux 版本 = ${LVER:-unknown}"
    echo "::notice title=Kernel::Linux ${LVER:-unknown}"
else
    echo "⚠️ 未找到 include/kernel-$KVER（仓库可能没有 $KVER 的配套文件）"
fi

# Actions 运行摘要页（Actions 页面 → Summary）
{
    echo "### 内核版本"
    echo ""
    echo "| 项 | 值 |"
    echo "|---|---|"
    echo "| KERNEL_PATCHVER | \`${KVER}\` |"
    echo "| 来源 | $KMODE |"
    echo "| Linux | \`${LVER:-unknown}\` |"
} >> "$GITHUB_STEP_SUMMARY"

echo "✅ SSH2 配置完成。"
