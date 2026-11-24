#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
build_root=/private/tmp/presscockpit-rebuild
mkdir -p "$build_root/modules"
export CLANG_MODULE_CACHE_PATH="$build_root/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$build_root/modules"
command_name=${1:?Usage: swiftpm.sh build|test [arguments]}
shift
exec swift "$command_name" --package-path "$repo_root" \
    --scratch-path "$build_root/swiftpm" --cache-path "$build_root/cache" \
    --config-path "$build_root/config" --security-path "$build_root/security" "$@"
