#!/bin/zsh
set -euo pipefail
umask 077
repo_root=${0:A:h:h}
cache_root=$("$repo_root/scripts/build-directory.sh" "${PRESSCOCKPIT_BUILD_ROOT:-$HOME/Library/Caches/PressCockpit}")
build_root=$("$repo_root/scripts/build-directory.sh" "$cache_root/workspace-review")
"$repo_root/scripts/build-directory.sh" "$build_root/modules" >/dev/null
[[ ! -L "$build_root/PressCockpitEditor" ]] || { print -u2 "Unsafe review executable symlink"; exit 1; }
sources=("$repo_root"/Sources/PressCockpitEditor/*.swift)
sources=(${sources:#*/main.swift})
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$build_root/modules" "${sources[@]}" \
  "$repo_root/Experiments/2026-12-05-design-system/WorkspaceReview.swift" \
  -o "$build_root/PressCockpitEditor"
app_path="$build_root/PressCockpit UI Review.app"
for bundle_dir in "$app_path" "$app_path/Contents" "$app_path/Contents/MacOS"; do
  "$repo_root/scripts/build-directory.sh" "$bundle_dir" >/dev/null
done
for bundle_file in "$app_path/Contents/Info.plist" "$app_path/Contents/MacOS/PressCockpitEditor" "$app_path/Contents/MacOS/PressCockpitEditor.next"; do
  [[ ! -L "$bundle_file" ]] || { print -u2 "Unsafe review bundle symlink"; exit 1; }
done
cp "$repo_root/Support/Info.plist" "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier nl.presscockpit.workspace-review' "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName PressCockpit UI Review' "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName PressCockpit UI Review' "$app_path/Contents/Info.plist"
cp "$build_root/PressCockpitEditor" "$app_path/Contents/MacOS/PressCockpitEditor.next"
mv -f "$app_path/Contents/MacOS/PressCockpitEditor.next" "$app_path/Contents/MacOS/PressCockpitEditor"
codesign --force --sign - "$app_path"
if [[ ${1:-} == --build ]]; then
  print -r -- "$app_path"
  exit 0
fi
exec open -a "$app_path"
