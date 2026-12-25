#!/usr/bin/env bash
# custom/custom-s20.sh —— LEDE CLX S20 系列一键注入
#   S20L : LEDE 11d67ef 原生 dtsi/dts，只加 supergateway 别名
#   S20M : 复用 S20L dtsi，禁用 wifi，补 serial0 alias + usb
#   S20P : 复用 S20L dtsi，加 GMAC1(phy7) + phy5 + MT7531 端口映射 + serial0/usb
#
# 用法（在 LEDE 源码根目录）: bash custom/custom-s20.sh
# 幂等；锚点/文件状态不符会 ERROR 退出。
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
{ [ -f "$S20L_DTS" ] || [ -f "$S20L_DTSI" ]; } || die "找不到 mt7986a-clx-s20l.dts/.dtsi（基线需含 LEDE 11d67ef CLX S20L）"

# ---------------------------------------------------------------- 1. S20L 归一化
echo "[1/5] S20L: 归一化为 .dtsi(公共) + 薄 .dts(含 supergateway,s20l)"
python3 - "$S20L_DTS" "$S20L_DTSI" <<'PY'
import os, re, sys

dts, dtsi = sys.argv[1], sys.argv[2]

if os.path.isfile(dtsi):
    base = open(dtsi, encoding="utf-8").read()
    print("  已有 .dtsi，沿用")
else:
    base = open(dts, encoding="utf-8").read()
    base = re.sub(r"^\s*/dts-v1/;\s*\n", "", base, count=1, flags=re.M)
    open(dtsi, "w", encoding="utf-8").write(base)
    print("  已从 .dts 拆出 .dtsi")

if re.search(r"^\s*/dts-v1/;", base, re.M):          # dtsi 不能带 /dts-v1/;
    base = re.sub(r"^\s*/dts-v1/;\s*\n", "", base, count=1, flags=re.M)
    open(dtsi, "w", encoding="utf-8").write(base)

cur = open(dts, encoding="utf-8").read() if os.path.isfile(dts) else ""

if '#include "mt7986a-clx-s20l.dtsi"' in cur:
    # 已经是薄包装（LEDE 上游自带或上次跑过）→ 只就地补 compatible，保留 aliases/leds/usb
    if '"supergateway,s20l"' not in cur:
        new = cur.replace('"clx,s20l"', '"clx,s20l", "supergateway,s20l"', 1)
        if new == cur:
            sys.exit('ERROR: wrapper 里找不到 "clx,s20l" compatible，请检查 ' + dts)
        open(dts, "w", encoding="utf-8").write(new)
        print("  已就地补 wrapper 的 compatible")
    else:
        print("  wrapper 已含 supergateway,s20l，跳过")
else:
    # 原始整份 .dts（内容已在 .dtsi）→ 写薄包装
    m = re.search(r'compatible\s*=\s*([^;]*"clx,s20l"[^;]*);', base)
    compat = m.group(1).strip() if m else '"clx,s20l", "mediatek,mt7986a"'
    if '"supergateway,s20l"' not in compat:
        compat = compat.replace('"clx,s20l"', '"clx,s20l", "supergateway,s20l"', 1)
    m = re.search(r'model\s*=\s*([^;]*"CLX S20L"[^;]*);', base)
    model = m.group(1).strip() if m else '"CLX S20L"'
    open(dts, "w", encoding="utf-8").write(
        "// SPDX-License-Identifier: GPL-2.0-or-later OR MIT\n\n"
        "/dts-v1/;\n"
        '#include "mt7986a-clx-s20l.dtsi"\n\n'
        "/ {\n"
        f"\tmodel = {model};\n"
        f"\tcompatible = {compat};\n"
        "};\n")
    print("  已写薄 .dts 包装（含 supergateway,s20l）")
PY

# ---------------------------------------------------------------- 2. S20M DTS
echo "[2/5] 写 mt7986a-clx-s20m.dts"
cat > "$S20M_DTS" <<'EOF'
// SPDX-License-Identifier: GPL-2.0-or-later OR MIT

/dts-v1/;
#include "mt7986a-clx-s20l.dtsi"

/ {
	model = "CLX S20M";
	compatible = "clx,s20m", "supergateway,s20m", "mediatek,mt7986a";

	aliases {
		serial0 = &uart0;
	};
};

&wifi {
	status = "disabled";
};

&ssusb {
	vusb33-supply = <&reg_3p3v>;
	vbus-supply = <&reg_5v>;
	status = "okay";
};

&usb_phy {
	status = "okay";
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
		serial0 = &uart0;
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

&ssusb {
	vusb33-supply = <&reg_3p3v>;
	vbus-supply = <&reg_5v>;
	status = "okay";
};

&usb_phy {
	status = "okay";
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
grep -q 'serial0 = &uart0;' "$S20M_DTS" || die "s20m dts 缺 serial0 alias"
grep -q 'serial0 = &uart0;' "$S20P_DTS" || die "s20p dts 缺 serial0 alias"
grep -q '^define Device/clx_s20m' "$MK" || die "filogic.mk 缺 clx_s20m"
grep -q '^define Device/clx_s20p' "$MK" || die "filogic.mk 缺 clx_s20p"
[ "$(grep -c 'clx,s20m' "$UP")" -eq 2 ] || die "platform.sh clx,s20m 不是 2 处"
[ "$(grep -c 'clx,s20p' "$UP")" -eq 2 ] || die "platform.sh clx,s20p 不是 2 处"

echo
git status --short 2>/dev/null || true
echo "OK: 注入完成。下一步 ./scripts/feeds update -a && ./scripts/feeds install -a && make defconfig && make -j\$(nproc) V=s"
