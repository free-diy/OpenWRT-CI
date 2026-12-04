# ==============================================================================
# 将各类 VPN 菜单项归一化移动至 LuCI 的 "服务 (services)" 菜单栏下
# ==============================================================================
echo "[Menu] 正在整理 LuCI 菜单目录 (VPN -> Services)..."

# 1. 处理新版 LuCI JSON 菜单 (root/usr/share/luci/menu.d/*.json)
find package feeds -type f -path "*/root/usr/share/luci/menu.d/*.json" 2>/dev/null | while read -r f; do
    if grep -q '"admin/vpn' "$f" 2>/dev/null; then
        # 如果文件里单独定义了 "admin/vpn" 顶层父节点，直接删掉该父节点块，避免左侧出现空 VPN 栏
        sed -i '/"admin\/vpn"[[:space:]]*:[[:space:]]*{/,/^[[:space:]]*},/d' "$f"
        # 将所有 "admin/vpn/xxx" 替换为 "admin/services/xxx"
        sed -i 's,"admin/vpn/,"admin/services/,g' "$f"
        echo "  [JSON] 已处理: $f"
    fi
done

# 2. 处理旧版 LuCI Lua 控制器 (luasrc/controller/*.lua)
find package feeds -type f -path "*/luasrc/controller/*.lua" 2>/dev/null | while read -r f; do
    if grep -qE 'admin.*vpn' "$f" 2>/dev/null; then
        # 删掉单独声明顶层 "admin", "vpn" 节点的 entry 行
        sed -i '/entry([[:space:]]*{[[:space:]]*"admin"[[:space:]]*,[[:space:]]*"vpn"[[:space:]]*}/d' "$f"
        # 替换 entry({"admin", "vpn", "xxx"} -> entry({"admin", "services", "xxx"}
        sed -i 's/\("admin"[[:space:]]*,[[:space:]]*\)"vpn"/\1"services"/g' "$f"
        # 替换 admin/vpn/ 路径字符串
        sed -i 's,admin/vpn/,admin/services/,g' "$f"
        echo "  [LUA]  已处理: $f"
    fi
done

# 3. 处理视图模板 (.htm) 中的硬编码跳转路径
find package feeds -type f -path "*/luasrc/view/*.htm" 2>/dev/null | while read -r f; do
    if grep -q 'admin/vpn/' "$f" 2>/dev/null; then
        sed -i 's,admin/vpn/,admin/services/,g' "$f"
        echo "  [HTM]  已处理: $f"
    fi
done

echo "[Menu] 菜单整理完成。"
