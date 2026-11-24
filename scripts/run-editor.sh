#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
build_root=/private/tmp/presscockpit-rebuild
"$repo_root/scripts/swiftpm.sh" build -c release
binary_dir=$("$repo_root/scripts/swiftpm.sh" build -c release --show-bin-path)
app_path="$build_root/PressCockpit Editor.app"
mkdir -p "$app_path/Contents/MacOS"
cp "$repo_root/Support/Info.plist" "$app_path/Contents/Info.plist"
cp "$binary_dir/PressCockpitEditor" "$app_path/Contents/MacOS/PressCockpitEditor.next"
# Preserve the mapped executable of any editor process that is still running.
mv -f "$app_path/Contents/MacOS/PressCockpitEditor.next" "$app_path/Contents/MacOS/PressCockpitEditor"
codesign --force --sign - "$app_path"
exec open -a "$app_path" --args "$@"
