# 通用化修复 x86_64 后端 getBuiltinEthernetPorts 漏报网卡（兼容 eth* / enp* / ens* 等命名）
LUCI_UCODE="feeds/luci/modules/luci-base/root/usr/share/rpcd/ucode/luci"
if [[ "${TARGET_ID:-}" == x86_openwrt* ]] && [ -f "$LUCI_UCODE" ]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "⚠️ 未找到 python3，跳过 luci ucode 网口补丁"
  else
    python3 - "$LUCI_UCODE" "${TARGET_ID:-x86_openwrt}" <<'PY'
from pathlib import Path
import re, shutil, sys

p = Path(sys.argv[1])
target_tag = re.sub(r"[^A-Za-z0-9_.-]+", "_", sys.argv[2])
src = p.read_text(encoding="utf-8")
marker = "/* x86_64_generic_netdev_fix */"

if marker in src:
    print("ℹ️ luci ucode 通用网口补丁已存在，跳过")
    sys.exit(0)

m_start = re.search(r"getBuiltinEthernetPorts\s*\([^)]*\)\s*\{", src)
if not m_start:
    print("⚠️ 未定位到 getBuiltinEthernetPorts，跳过修改")
    sys.exit(0)

def scan_block(text, brace_pos):
    depth = 0
    in_str = None
    escape = False
    for i in range(brace_pos, len(text)):
        ch = text[i]
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == in_str:
                in_str = None
            continue
        if ch in ("'", '"', "`"):
            in_str = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i + 1
    return None

start = m_start.start()
end = scan_block(src, m_start.end() - 1)
if end is None:
    print("⚠️ 未找到 getBuiltinEthernetPorts 闭合括号，跳过修改")
    sys.exit(0)

fn_src = src[start:end]

replacement_block = """\t\t\t\t\t/* x86_64_generic_netdev_fix */
\t\t\t\t\tif (uname().machine in [ 'x86_64' ]) {
\t\t\t\t\t\tfor (let netdev in lsdir('/sys/class/net')) {
\t\t\t\t\t\t\tif (netdev == 'lo' || match(netdev, /\\./))
\t\t\t\t\t\t\t\tcontinue;

\t\t\t\t\t\t\tif (match(netdev, /^(br|bond|veth|ifb|sit|gre|ip6tnl|tun|tap|wg|dae|ppp|docker|virbr)/))
\t\t\t\t\t\t\t\tcontinue;

\t\t\t\t\t\t\tif (realpath(`/sys/class/net/${netdev}/device`) == null)
\t\t\t\t\t\t\t\tcontinue;

\t\t\t\t\t\t\tif (length(filter(ports, port => port.device == netdev)))
\t\t\t\t\t\t\t\tcontinue;

\t\t\t\t\t\t\tpush(ports, { role: 'unknown', device: netdev });
\t\t\t\t\t\t}
\t\t\t\t\t}"""

patterns = [
    r"(?ms)[ \t]*/\* Workaround for targets that do not enumerate[^\n]*\n[ \t]*if\s*\(\s*uname\(\)\.machine\s+in\s*\[\s*'x86_64'\s*\]\s*&&[\s\S]*?\n[ \t]*\}\s*\n[ \t]*\}",
    r"(?ms)[ \t]*if\s*\(\s*uname\(\)\.machine\s+in\s*\[\s*'x86_64'\s*\]\s*\)\s*\{[\s\S]*?push\(\s*ports\s*,\s*\{[^\n]*\}\s*\);\s*\n[ \t]*\}",
]

new_fn = None
for pat in patterns:
    candidate, count = re.subn(pat, replacement_block, fn_src, count=1)
    if count == 1:
        new_fn = candidate
        break

if new_fn is None:
    print("⚠️ 未匹配到 x86_64 枚举块，跳过修改以防破坏 rpcd")
    sys.exit(0)

updated = src[:start] + new_fn + src[end:]
m_new = re.search(r"getBuiltinEthernetPorts\s*\([^)]*\)\s*\{", updated)
if not m_new or scan_block(updated, m_new.end() - 1) is None or marker not in updated:
    print("⚠️ 写入后结构校验失败，放弃写入")
    sys.exit(0)

bak_dir = Path("/tmp/luci-ucode-bak")
bak_dir.mkdir(parents=True, exist_ok=True)
shutil.copy2(p, bak_dir / f"luci.{target_tag}.bak")

p.write_text(updated, encoding="utf-8")
print("✅ 已应用通用 x86_64 网卡枚举补丁")
PY
  fi
fi
