#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
build_root=/private/tmp/presscockpit-design-preview
mkdir -p "$build_root/modules"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$build_root/modules" \
  "$repo_root/Sources/PressCockpitEditor/WorkspaceAppearance.swift" \
  "$repo_root/Sources/PressCockpitEditor/WorkspaceComponents.swift" \
  "$repo_root/Experiments/2026-12-05-design-system/DesignPreview.swift" \
  -o "$build_root/PressCockpitDesignPreview"
if [[ ${1:-} == --check ]]; then
  exec "$build_root/PressCockpitDesignPreview" --check
fi
app_path="$build_root/PressCockpit Design Preview.app"
mkdir -p "$app_path/Contents/MacOS"
cp "$build_root/PressCockpitDesignPreview" "$app_path/Contents/MacOS/PressCockpitDesignPreview.next"
mv -f "$app_path/Contents/MacOS/PressCockpitDesignPreview.next" "$app_path/Contents/MacOS/PressCockpitDesignPreview"
cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>nl.presscockpit.design-preview</string>
<key>CFBundleName</key><string>PressCockpit Design Preview</string>
<key>CFBundleExecutable</key><string>PressCockpitDesignPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app_path"
if [[ ${1:-} == --build ]]; then
  print -r -- "$app_path"
  exit 0
fi
exec open -a "$app_path" --args "$@"
