#!/usr/bin/env bash
# 离线单元测试：借用月读仓库的测试运行器与桩，把本仓库的插件目录和 tests/ 加进 LUA_PATH。
# 用法：MOON_DIR=/path/to/moon tools/run-tests.sh [spec 文件…]
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
: "${MOON_DIR:?请把 MOON_DIR 设为月读仓库路径}"
paths="$here/tests/?.lua;$here/tests/?/init.lua"
for plugin in "$here"/moonsource-*.koplugin; do
    paths="$paths;$plugin/?.lua"
done
export LUA_PATH="$paths;;"
if [ "$#" -eq 0 ]; then
    set -- $(find "$here/tests" -name '*_spec.lua' | sort)
fi
cd "$MOON_DIR"
exec luajit tests/run.lua "$@"

