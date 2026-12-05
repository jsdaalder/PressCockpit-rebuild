#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
build_root=$("$repo_root/scripts/build-directory.sh" "${PRESSCOCKPIT_BUILD_ROOT:-$HOME/Library/Caches/PressCockpit}")
"$repo_root/scripts/swiftpm.sh" build -c release
binary_dir=$("$repo_root/scripts/swiftpm.sh" build -c release --show-bin-path)
app_path="$build_root/PressCockpit Editor.app"
for bundle_dir in "$app_path" "$app_path/Contents" "$app_path/Contents/MacOS"; do
    if [[ -e "$bundle_dir" || -L "$bundle_dir" ]]; then
        [[ ! -L "$bundle_dir" && -d "$bundle_dir" ]] || { print -u2 "Unsafe app bundle directory: $bundle_dir"; exit 1; }
        [[ $(stat -f %u "$bundle_dir") == $(id -u) && $(stat -f %Lp "$bundle_dir") == 700 ]] || { print -u2 "Unsafe app bundle ownership or permissions: $bundle_dir"; exit 1; }
    else
        mkdir -m 700 "$bundle_dir"
    fi
done
for bundle_file in "$app_path/Contents/Info.plist" "$app_path/Contents/MacOS/PressCockpitEditor" "$app_path/Contents/MacOS/PressCockpitEditor.next"; do
    [[ ! -L "$bundle_file" ]] || { print -u2 "Unsafe app bundle symlink: $bundle_file"; exit 1; }
    if [[ -e "$bundle_file" ]]; then
        [[ -f "$bundle_file" && $(stat -f %u "$bundle_file") == $(id -u) ]] || { print -u2 "Unsafe app bundle file: $bundle_file"; exit 1; }
        bundle_mode=$(stat -f %Lp "$bundle_file")
        [[ $(( 8#$bundle_mode & 8#022 )) -eq 0 ]] || { print -u2 "Writable app bundle file: $bundle_file"; exit 1; }
    fi
done
cp "$repo_root/Support/Info.plist" "$app_path/Contents/Info.plist"
cp "$binary_dir/PressCockpitEditor" "$app_path/Contents/MacOS/PressCockpitEditor.next"
# Preserve the mapped executable of any editor process that is still running.
mv -f "$app_path/Contents/MacOS/PressCockpitEditor.next" "$app_path/Contents/MacOS/PressCockpitEditor"
codesign --force --sign - "$app_path"
exec open -a "$app_path" --args "$@"
