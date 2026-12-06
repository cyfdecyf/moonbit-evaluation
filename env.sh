# 会话级环境：仅在当前 shell 中 source，不修改任何系统配置
# 所有路径基于本文件所在目录（项目根目录）计算，因此可以在任意工作目录下 source
_MB_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" && pwd)"
export MOON_HOME="$_MB_ROOT/.moon"
export PATH="$_MB_ROOT/.moon/bin:$_MB_ROOT/.node/bin:$PATH"
export UV_CACHE_DIR="$_MB_ROOT/.uvcache"
export UV_PYTHON_DOWNLOADS=never
unset _MB_ROOT
