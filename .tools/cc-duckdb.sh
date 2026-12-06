#!/bin/sh
# 让 gcc 优先搜索项目目录内的 DuckDB 头文件与库（不修改系统）。
# 用法：MOON_CC=<项目根目录>/.tools/cc-duckdb.sh moon build --target native ...
# 库路径基于本脚本所在位置计算；-lduckdb 本身由 analysis/duck/cmd/main/moon.pkg 的 cc-link-flags 提供。
D="$(cd -- "$(dirname -- "$0")/duckdb" && pwd)"
exec cc -I"$D" -L"$D" -Wl,-rpath,"$D" "$@"
