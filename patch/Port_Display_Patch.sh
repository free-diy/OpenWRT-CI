#!/usr/bin/env bash
set -u

LUCI_UCODE="feeds/luci/modules/luci-base/root/usr/share/rpcd/ucode/luci"
CONFIG_PATH=".config"

if [ ! -f "$CONFIG_PATH" ]; then
  echo "ℹ️ 跳过 luci ucode 补丁：未找到 $CONFIG_PATH"
  exit 0
fi

if [ ! -f "$LUCI_UCODE" ]; then
  echo "⚠️ 跳过 luci ucode 补丁：未找到 $LUCI_UCODE"
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "⚠️ 未找到 python3，跳过 luci ucode 网口补丁"
  exit 0
fi

ARCH_LIST=""
MATCH_REASON=""

# 1. x86 / x86_64（完整版 + diffconfig 精简版）
if grep -Eq '^(CONFIG_TARGET_x86(_64)?=y|CONFIG_TARGET_x86_[A-Za-z0-9_]+=y|CONFIG_TARGET_BOARD="x86"|CONFIG_ARCH="x86_64"|CONFIG_TARGET_ARCH_PACKAGES="x86_64")' "$CONFIG_PATH"; then
  ARCH_LIST="'x86_64'"
  MATCH_REASON=".config -> x86_64"

# 2. aarch64 / arm64（覆盖 mediatek filogic/mt7622、rockchip armv8、armsr armv8、bcm27xx bcm2711/2712、qualcommax、ipq807x 等精简配置）
elif grep -Eq '^(CONFIG_ARCH="aarch64"|CONFIG_TARGET_ARCH_PACKAGES="(aarch64|.*_aarch64)"|CONFIG_TARGET_(mediatek|rockchip|armsr|qualcommax|ipq807x|ipq60xx|ipq50xx|bcm27xx_bcm2711|bcm27xx_bcm2712|mvebu_cortexa53|mvebu_cortexa72)([_=]|$))' "$CONFIG_PATH"; then
  ARCH_LIST="'aarch64'"
  MATCH_REASON=".config -> aarch64"

# 3. armv7l / arm32
elif grep -Eq '^(CONFIG_ARCH="arm"|CONFIG_TARGET_ARCH_PACKAGES=".*arm.*"|CONFIG_TARGET_(ipq40xx|bcm27xx_bcm2709|bcm27xx_bcm2710|mvebu_cortexa9|sunxi)([_=]|$))' "$CONFIG_PATH"; then
  ARCH_LIST="'armv7l'"
  MATCH_REASON=".config -> armv7l"

# 4. mips64
elif grep -Eq '^(CONFIG_ARCH="mips64"|CONFIG_TARGET_ARCH_PACKAGES=".*mips64.*"|CONFIG_TARGET_octeon([_=]|$))' "$CONFIG_PATH"; then
  ARCH_LIST="'mips64'"
  MATCH_REASON=".config -> mips64"

# 5. mips / mipsel
elif grep -Eq '^(CONFIG_ARCH="mips"|CONFIG_ARCH="mipsel"|CONFIG_TARGET_(ramips|ath79|lantiq)([_=]|$))' "$CONFIG_PATH"; then
  ARCH_LIST="'mips'"
  MATCH_REASON=".config -> mips"

# 6. riscv64
elif grep -Eq '^(CONFIG_ARCH="riscv64"|CONFIG_TARGET_ARCH_PACKAGES=".*riscv64.*"|CONFIG_TARGET_sifiveu([_=]|$))' "$CONFIG_PATH"; then
  ARCH_LIST="'riscv64'"
  MATCH_REASON=".config -> riscv64"
fi

echo "🔍 [Port_Display_Patch] pwd=$(pwd) arch=[${ARCH_LIST:-none}] (${MATCH_REASON:-未匹配})"

if [ -z "$ARCH_LIST" ]; then
  echo "ℹ️ 跳过 luci ucode 补丁：.config 未匹配到已知目标架构"
  exit 0
fi

python3 -u - "$LUCI_UCODE" "$ARCH_LIST" <<'PY'
from pathlib import Path
import re, sys

p = Path(sys.argv[1])
arch_list = sys.argv[2]
src = p.read_text(encoding="utf-8")
marker = "/* universal_generic_netdev_fix */"

if marker in src:
    print("ℹ️ luci ucode 通用网口补丁已存在，跳过")
    sys.exit(0)

m_prop = re.search(r"\bgetBuiltinEthernetPorts\s*:\s*\{", src)
if not m_prop:
    print("⚠️ 未定位到 getBuiltinEthernetPorts 属性，跳过修改")
    sys.exit(0)

prop_offset = m_prop.end() - 1
m_call = re.search(r"\bcall\s*:\s*function\s*\([^)]*\)\s*\{", src[prop_offset:])
if not m_call:
    print("⚠️ 未定位到 getBuiltinEthernetPorts.call 函数，跳过修改")
    sys.exit(0)

def scan_block(text, brace_pos):
    depth = 0
    in_str = None
    escape = False
    in_line_comment = False
    in_block_comment = False
    i = brace_pos
    n = len(text)
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
            i += 1
            continue
        if in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == in_str:
                in_str = None
            i += 1
            continue
        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            in_block_comment = True
            i += 2
            continue
        if ch in ("'", '"', "`"):
            in_str = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return None

fn_start = prop_offset + m_call.start()
fn_brace = prop_offset + m_call.end() - 1
fn_end = scan_block(src, fn_brace)
if fn_end is None:
    print("⚠️ 未找到 getBuiltinEthernetPorts.call 闭合括号，跳过修改")
    sys.exit(0)

fn_src = src[fn_start:fn_end]

replacement_block = f"""\t\t\t/* universal_generic_netdev_fix */
\t\t\tif (uname().machine in [ {arch_list} ]) {{
\t\t\t\tfor (let netdev in lsdir('/sys/class/net')) {{
\t\t\t\t\tif (netdev == 'lo' || match(netdev, /\\./))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (match(netdev, /^(br|bond|veth|ifb|sit|gre|ip6tnl|tun|tap|wg|dae|ppp|docker|virbr|tailscale|zt)/))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (realpath(`/sys/class/net/${{netdev}}/device`) == null)
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (length(filter(ports, port => port.device == netdev)))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tpush(ports, {{ role: 'unknown', device: netdev }});
\t\t\t\t}}
\t\t\t}}"""

m_if = re.search(
    r"(?:[ \t]*/\* Workaround for targets that do not enumerate[^\n]*\n)?[ \t]*if\s*\(\s*uname\(\)\.machine\s+in\s*\[[^\]]+\][^{]*\{",
    fn_src,
)

if m_if:
    if_start = m_if.start()
    if_end = scan_block(fn_src, m_if.end() - 1)
    if if_end is None:
        print("⚠️ 未找到现有架构枚举块闭合括号，跳过修改")
        sys.exit(0)
    new_fn = fn_src[:if_start] + replacement_block + fn_src[if_end:]
else:
    m_ret = re.search(r"[ \t]*return\s*\{\s*result\s*:\s*ports\s*\}\s*;", fn_src)
    if not m_ret:
        print("⚠️ 未定位到 return { result: ports }，跳过修改以防破坏 rpcd")
        sys.exit(0)
    new_fn = fn_src[:m_ret.start()] + replacement_block + "\n\n" + fn_src[m_ret.start():]

updated = src[:fn_start] + new_fn + src[fn_end:]

m_prop2 = re.search(r"\bgetBuiltinEthernetPorts\s*:\s*\{", updated)
prop2_offset = m_prop2.end() - 1 if m_prop2 else 0
m_call2 = re.search(r"\bcall\s*:\s*function\s*\([^)]*\)\s*\{", updated[prop2_offset:]) if m_prop2 else None
if not m_call2 or scan_block(updated, prop2_offset + m_call2.end() - 1) is None or marker not in updated:
    print("⚠️ 写入后结构校验失败，放弃写入")
    sys.exit(0)

p.write_text(updated, encoding="utf-8")
print(f"✅ 已应用通用网卡枚举补丁 (machine in [ {arch_list} ])")
PY
