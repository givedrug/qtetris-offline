#!/bin/bash
# ============================================================
#  QTetris 打包器 —— 双击即把项目编译成 QTetris.app
#  产物: build/QTetris.app(无签名自用,可拖进"应用程序"或直接双击玩)
# ============================================================
cd "$(dirname "$0")/.."       # 脚本在 scripts/ 下,Finder cwd=$HOME,切回项目根

# 任意退出路径都留窗口,方便看输出/报错
pause_exit() {
    echo
    echo "$1"
    echo "按任意键关闭窗口..."
    read -n 1 -s
    exit "${2:-0}"
}
fail() { pause_exit "✗ $1" 1; }

echo "============================================"
echo "   QTetris 单机版 · 打包器"
echo "============================================"
echo

# --- 依赖预检 ---
command -v swift >/dev/null 2>&1 || fail "未找到 swift。请先装 Xcode 命令行工具:  xcode-select --install"

# --- 调底层 build 脚本(CLI 与双击共用同一套逻辑) ---
echo "==> 开始编译打包(首次较慢,请稍候)..."
echo
if ! bash scripts/build-app.sh; then
    fail "打包失败,请把上面的红色报错发给狗哥"
fi

APP="$(pwd)/build/QTetris.app"
[ -d "$APP" ] || fail "没找到产物 $APP"

echo
echo "============================================"
echo "  ✓ 打包成功!"
echo "  产物: $APP"
echo "============================================"
echo
echo "  · 双击 QTetris.app 即可开玩"
echo "  · 想常驻:把它拖进「应用程序」文件夹"
echo "  · 首次打开若被拦:右键→打开,或"
echo "    系统设置→隐私与安全性→仍要打开"
echo

# Finder 里高亮显示产物
open -R "$APP"

pause_exit "完成 🎮"
