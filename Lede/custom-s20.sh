#!/usr/bin/env bash
# custom/custom-s20.sh —— LEDE CLX S20 系列一键注入
#   S20L : LEDE 11d67ef 原生 DTS，仅加 supergateway 别名
#   S20M : 复用 S20L DTSI，禁用 wifi
#   S20P : 复用 S20L DTSI，加 GMAC1(phy7) + phy5 + MT7531 端口映射
#
# 用法（在 LEDE 源码根目录）: bash custom/custom-s20.sh
# 幂等；锚点找不到会 ERROR 退出。
set -euo pipefail

TOP=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
cd "$TOP"

DTS=target/linux/mediatek/dts
MK=target/linux/mediatek/image/filogic.mk
UP=target/linux/mediatek/filogic/base-files/lib/upgrade/platform.sh
S20L_DTS=$DTS/mt7986a-clx-s20l.dts
S20L_DTSI=$DTS/mt7986a-clx-s20l.dtsi
S20M_DTS=$DTS/mt7986a-clx-s20m.dts
S20P_DTS=$DTS/mt7986a-clx-s20p.dts

die() { echo "ERROR: $*" >&2; exit 1; }
[ -d "$DTS" ] && [ -f "$MK" ] && [ -f "$UP" ] || die "不是 LEDE 源码根目录 ($TOP)"
{ [ -f "$S20L_DTS" ] || [ -f "$S20L_DTSI" ]; } || die "找不到 mt7986a-clx-s20l.dts（基线需含 LEDE 11d67ef CLX S20L）"

# ---------------------------------------------------------------- 1. S20L 拆分
echo "[1/5] S20L: .dts -> .dtsi + 薄 .dts"
if [ -f "$S20L_DTS" ] && [ ! -f "$S20L_DTSI" ]; then
  python3 - "$S20L_DTS" "$S20L_DTSI" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
src = re.sub(r"^\s*/dts-v1/;\s*\n", "", src, count=1, flags=re.M)
if "/dts-v1/" in src:
    sys.exit("ERROR: dtsi 里仍有 /dts-v1/")
open(sys.argv[2], "w", encoding="utf-8").write(src)
PY
  rm -f "$S20L_DTS"
fi

if [ ! -f "$S20L_DTS" ]; then
  python3 - "$S20L_DTSI" "$S20L_DTS" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'compatible\s*=\s*([^;]*"clx,s20l"[^;]*);', src)
compat = m.group(1).strip() if m else '"clx,s20l", "mediatek,mt7986a"'
if '"supergateway,s20l"' not in compat:
    compat = compat.replace('"clx,s20l"', '"clx,s20l", "supergateway,s20l"', 1)
m = re.search(r'model\s*=\s*([^;]*"CLX S20L"[^;]*);', src)
model = m.group(1).strip() if m else '"CLX S20L"'
open(sys.argv[2], "w", encoding="utf-8").write(
    "// SPDX-License-Identifier: GPL-2.0-or-later OR MIT\n\n"
    "/dts-v1/;\n"
    '#include "mt7986a-clx-s20l.dtsi"\n\n'
    "/ {\n"
    f"\tmodel = {model};\n"
    f"\tcompatible = {compat};\n"
    "};\n")
PY
fi

# ---------------------------------------------------------------- 2. S20M DTS
echo "[2/5] 写 mt7986a-clx-s20m.dts"
cat > "$S20M_DTS" <<'EOF'
// SPDX-License-Identifier: GPL-2.0-or-later OR MIT

/dts-v1/;
#include "mt7986a-clx-s20l.dtsi"

/ {
	model = "CLX S20M";
	compatible = "clx,s20m", "supergateway,s20m", "mediatek,mt7986a";
};

&wifi {
	status = "disabled";
};
EOF

# ---------------------------------------------------------------- 3. S20P DTS
echo "[3/5] 写 mt7986a-clx-s20p.dts"
cat > "$S20P_DTS" <<'EOF'
// SPDX-License-Identifier: GPL-2.0-or-later OR MIT

/dts-v1/;
#include <dt-bindings/gpio/gpio.h>
#include <dt-bindings/interrupt-controller/irq.h>
#include "mt7986a-clx-s20l.dtsi"

/ {
	model = "CLX S20P";
	compatible = "clx,s20p", "supergateway,s20p", "mediatek,mt7986a";

	aliases {
		label-mac-device = &gmac1;
	};
};

/* Independent GMAC1 2.5G interface */
&eth {
	gmac1: mac@1 {
		compatible = "mediatek,eth-mac";
		reg = <1>;
		nvmem-cells = <&macaddr_factory_24 0>;
		nvmem-cell-names = "mac-address";
		phy-mode = "2500base-x";
		phy-handle = <&phy7>;
	};
};

/* Dual external 2.5G PHY */
&mdio {
	phy5: ethernet-phy@5 {
		compatible = "ethernet-phy-ieee802.3-c45";
		reg = <5>;
		reset-assert-us = <100000>;
		reset-deassert-us = <100000>;
		reset-gpios = <&pio 48 GPIO_ACTIVE_LOW>;
		interrupt-parent = <&pio>;
		interrupts = <47 IRQ_TYPE_LEVEL_LOW>;
		realtek,aldps-enable;
		realtek,led-link-select = <0xa7 0x03 0x0>;
		realtek,led-act-select = <0x001b>;
	};

	phy7: ethernet-phy@7 {
		compatible = "ethernet-phy-ieee802.3-c45";
		reg = <7>;
		reset-assert-us = <100000>;
		reset-deassert-us = <100000>;
		reset-gpios = <&pio 6 GPIO_ACTIVE_LOW>;
		interrupt-parent = <&pio>;
		interrupts = <46 IRQ_TYPE_LEVEL_LOW>;
		realtek,aldps-enable;
		realtek,led-link-select = <0xa7 0x03 0x0>;
		realtek,led-act-select = <0x001b>;
	};
};

/* S20P switch port mapping */
&switch {
	ports {
		port@0 {
			label = "lan5";
			/delete-property/ nvmem-cells;
			/delete-property/ nvmem-cell-names;
		};

		port@5 {
			reg = <5>;
			label = "lan6";
			phy-mode = "2500base-x";
			phy-handle = <&phy5>;
		};
	};
};
EOF

# ---------------------------------------------------------------- 4. filogic.mk
echo "[4/5] 注册 filogic.mk"
python3 - "$MK" <<'PY'
import re, sys

p = sys.argv[1]
s = open(p, encoding="utf-8").read()

if "supergateway,s20l" not in s:
    m = re.search(r"(?ms)^define Device/clx_s20l\b.*?^endef\s*$", s)
    if not m:
        sys.exit("ERROR: filogic.mk 找不到 define Device/clx_s20l 块")
    seg = m.group(0).replace("\nendef", "\n  SUPPORTED_DEVICES += supergateway,s20l\nendef", 1)
    s = s[:m.start()] + seg + s[m.end():]

if "Device/clx_s20m" not in s:
    m = re.search(r"(?m)^TARGET_DEVICES \+= clx_s20l\s*$", s)
    if not m:
        sys.exit("ERROR: filogic.mk 找不到 'TARGET_DEVICES += clx_s20l' 行")

    s20m = "\n".join([
        "define Device/clx_s20m",
        "  DEVICE_VENDOR := CLX",
        "  DEVICE_MODEL := S20M",
        "  DEVICE_DTS := mt7986a-clx-s20m",
        "  DEVICE_DTS_DIR := ../dts",
        "  DEVICE_DTS_LOADADDR := 0x47000000",
        "  DEVICE_PACKAGES := automount e2fsprogs f2fsck mkf2fs kmod-usb3",
        "  SUPPORTED_DEVICES += clx,s20m supergateway,s20m",
        "  IMAGES := sysupgrade.bin",
        "  KERNEL := kernel-bin | lzma | \\",
        "\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb",
        "  KERNEL_INITRAMFS := kernel-bin | lzma | \\",
        "\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k",
        "  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata",
        "endef",
        "TARGET_DEVICES += clx_s20m",
    ]) + "\n"

    s20p = "\n".join([
        "define Device/clx_s20p",
        "  DEVICE_VENDOR := CLX",
        "  DEVICE_MODEL := S20P",
        "  DEVICE_DTS := mt7986a-clx-s20p",
        "  DEVICE_DTS_DIR := ../dts",
        "  DEVICE_DTS_LOADADDR := 0x47000000",
        "  DEVICE_PACKAGES := automount e2fsprogs f2fsck mkf2fs kmod-usb3 \\",
        "\tkmod-mt7986-firmware mt7986-wo-firmware",
        "  SUPPORTED_DEVICES += clx,s20p supergateway,s20p",
        "  IMAGES := sysupgrade.bin",
        "  KERNEL := kernel-bin | lzma | \\",
        "\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb",
        "  KERNEL_INITRAMFS := kernel-bin | lzma | \\",
        "\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k",
        "  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata",
        "endef",
        "TARGET_DEVICES += clx_s20p",
    ]) + "\n"

    s = s[:m.end()] + "\n\n" + s20m + "\n" + s20p + s[m.end():]

open(p, "w", encoding="utf-8").write(s)
print("filogic.mk OK")
PY

# ---------------------------------------------------------------- 5. platform.sh
echo "[5/5] 补 platform.sh"
python3 - "$UP" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
if "clx,s20m" in s:
    print("platform.sh 已有 clx,s20m，跳过"); sys.exit(0)

out, n = [], 0
for ln in s.splitlines(True):
    out.append(ln)
    if "clx,s20l" not in ln:
        continue
    indent = ln[:len(ln) - len(ln.lstrip())]
    body = ln.rstrip("\n")
    if body.endswith("|\\"):
        out.append(f"{indent}clx,s20m|\\\n")
        out.append(f"{indent}clx,s20p|\\\n")
        n += 1
    elif body.rstrip().endswith(")"):
        out[-1] = ln.replace("clx,s20l", "clx,s20l|clx,s20m|clx,s20p", 1)
        n += 1

if n < 2:
    sys.exit(f"ERROR: platform.sh 只匹配到 {n} 处 clx,s20l（期望 2 处: platform_do_upgrade / platform_copy_config）")
open(p, "w", encoding="utf-8").write("".join(out))
print(f"platform.sh: {n} 处已追加 clx,s20m / clx,s20p")
PY

# ---------------------------------------------------------------- 复核
grep -q 'supergateway,s20l' "$S20L_DTS" || die "s20l wrapper 未含 supergateway,s20l"
grep -q '^define Device/clx_s20m' "$MK"  || die "filogic.mk 缺 clx_s20m"
grep -q '^define Device/clx_s20p' "$MK"  || die "filogic.mk 缺 clx_s20p"
[ "$(grep -c 'clx,s20m' "$UP")" -eq 2 ] || die "platform.sh clx,s20m 不是 2 处"
[ "$(grep -c 'clx,s20p' "$UP")" -eq 2 ] || die "platform.sh clx,s20p 不是 2 处"

echo
git status --short 2>/dev/null || true
echo "OK: 注入完成。下一步 ./scripts/feeds update -a && ./scripts/feeds install -a && make defconfig && make -j\$(nproc) V=s"

