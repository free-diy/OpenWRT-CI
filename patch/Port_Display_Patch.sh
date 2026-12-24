#!/usr/bin/env bash
set -u

LUCI_UCODE="feeds/luci/modules/luci-base/root/usr/share/rpcd/ucode/luci"
CONFIG_PATH=".config"

IS_X86_TARGET=0
MATCH_REASON=""

if [ -f "$CONFIG_PATH" ]; then
  if grep -Eq '^(CONFIG_TARGET_x86(_64)?=y|CONFIG_TARGET_x86_[A-Za-z0-9_]+=y|CONFIG_TARGET_BOARD="x86"|CONFIG_ARCH="x86_64"|CONFIG_TARGET_ARCH_PACKAGES="x86_64")' "$CONFIG_PATH"; then
    IS_X86_TARGET=1
    MATCH_REASON=".config 命中 x86/x86_64"
  elif grep -Eq '^CONFIG_TARGET_(mediatek|rockchip|bcm27xx|armsr|ramips|ath79|ipq|mvebu|sunxi|sifiveu)([_=]|$)' "$CONFIG_PATH"; then
    IS_X86_TARGET=0
    MATCH_REASON=".config 明确为非 x86 平台"
  else
    IS_X86_TARGET=0
    MATCH_REASON=".config 未命中 x86/x86_64"
  fi
else
  IS_X86_TARGET=0
  MATCH_REASON="未找到 $CONFIG_PATH"
fi

echo "🔍 [Port_Display_Patch] pwd=$(pwd) match=${IS_X86_TARGET} (${MATCH_REASON})"

if [ "$IS_X86_TARGET" -ne 1 ]; then
  echo "ℹ️ 跳过 luci ucode 补丁：${MATCH_REASON}"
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

BAK_DIR="/tmp/luci-ucode-bak"
BAK_FILE="${BAK_DIR}/luci.config_x86_64.bak"

python3 -u - "$LUCI_UCODE" "$BAK_FILE" <<'PY'
from pathlib import Path
import re, shutil, sys

p = Path(sys.argv[1])
bak_file = Path(sys.argv[2])
src = p.read_text(encoding="utf-8")
marker = "/* x86_64_generic_netdev_fix */"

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

m_if = re.search(
    r"(?:[ \t]*/\* Workaround for targets that do not enumerate[^\n]*\n)?[ \t]*if\s*\(\s*uname\(\)\.machine\s+in\s*\[\s*'x86_64'\s*\][^{]*\{",
    fn_src,
)
if not m_if:
    print("⚠️ 未匹配到 x86_64 枚举块，跳过修改以防破坏 rpcd")
    sys.exit(0)

if_start = m_if.start()
if_brace = m_if.end() - 1
if_end = scan_block(fn_src, if_brace)
if if_end is None:
    print("⚠️ 未找到 x86_64 枚举块闭合括号，跳过修改")
    sys.exit(0)

replacement_block = """\t\t\t/* x86_64_generic_netdev_fix */
\t\t\tif (uname().machine in [ 'x86_64' ]) {
\t\t\t\tfor (let netdev in lsdir('/sys/class/net')) {
\t\t\t\t\tif (netdev == 'lo' || match(netdev, /\\./))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (match(netdev, /^(br|bond|veth|ifb|sit|gre|ip6tnl|tun|tap|wg|dae|ppp|docker|virbr|tailscale|zt)/))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (realpath(`/sys/class/net/${netdev}/device`) == null)
\t\t\t\t\t\tcontinue;

\t\t\t\t\tif (length(filter(ports, port => port.device == netdev)))
\t\t\t\t\t\tcontinue;

\t\t\t\t\tpush(ports, { role: 'unknown', device: netdev });
\t\t\t\t}
\t\t\t}"""

new_fn = fn_src[:if_start] + replacement_block + fn_src[if_end:]
updated = src[:fn_start] + new_fn + src[fn_end:]

m_prop2 = re.search(r"\bgetBuiltinEthernetPorts\s*:\s*\{", updated)
prop2_offset = m_prop2.end() - 1 if m_prop2 else 0
m_call2 = re.search(r"\bcall\s*:\s*function\s*\([^)]*\)\s*\{", updated[prop2_offset:]) if m_prop2 else None
if not m_call2 or scan_block(updated, prop2_offset + m_call2.end() - 1) is None or marker not in updated:
    print("⚠️ 写入后结构校验失败，放弃写入")
    sys.exit(0)

bak_file.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(p, bak_file)

p.write_text(updated, encoding="utf-8")
print("✅ 已应用通用 x86_64 网卡枚举补丁")
PY

if command -v ucode >/dev/null 2>&1; then
  if ! ucode -c "$LUCI_UCODE" >/dev/null 2>&1; then
    echo "❌ ucode 语法校验失败，正在回滚备份..."
    [ -f "$BAK_FILE" ] && cp -f "$BAK_FILE" "$LUCI_UCODE"
    exit 1
  fi
fi
```[cite: 2, 4, 7, 8]
