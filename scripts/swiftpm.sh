#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
build_root=$("$repo_root/scripts/build-directory.sh" "${PRESSCOCKPIT_BUILD_ROOT:-$HOME/Library/Caches/PressCockpit}")
for name in modules swiftpm cache config security; do
    build_subdir="$build_root/$name"
    if [[ -e "$build_subdir" || -L "$build_subdir" ]]; then
        [[ ! -L "$build_subdir" && -d "$build_subdir" ]] || { print -u2 "Unsafe Swift build path: $build_subdir"; exit 1; }
        build_mode=$(stat -f %Lp "$build_subdir")
        [[ $(stat -f %u "$build_subdir") == $(id -u) && $(( 8#$build_mode & 8#022 )) -eq 0 ]] || { print -u2 "Unsafe Swift build ownership or permissions: $build_subdir"; exit 1; }
    else
        mkdir -m 700 "$build_subdir"
    fi
done
export CLANG_MODULE_CACHE_PATH="$build_root/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$build_root/modules"
command_name=${1:?Usage: swiftpm.sh build|test [arguments]}
shift
exec swift "$command_name" --package-path "$repo_root" \
    --scratch-path "$build_root/swiftpm" --cache-path "$build_root/cache" \
    --config-path "$build_root/config" --security-path "$build_root/security" "$@"
