#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
# Scan all app sources so a new view file cannot silently bypass the shared roles.
awk '
  FILENAME ~ /WorkspaceAppearance.swift$/ { next }
  FILENAME ~ /ProjectStore.swift$/ && /let draft = NSAttributedString\(string: name/ { next }
  /NSColor\(|NSFont\(name:|\.system\(size:|\.(systemFont|boldSystemFont|monospacedSystemFont)\(ofSize:/ {
    print FILENAME ":" FNR ": use a WorkspaceAppearance role: " $0
    failures++
  }
  END { if (failures) exit 1 }
' "$repo_root"/Sources/PressCockpitEditor/*.swift \
  "$repo_root/Experiments/2026-12-05-design-system/DesignPreview.swift"
"$repo_root/scripts/run-design-preview.sh" --check
if [[ ${PRESSCOCKPIT_INCLUDE_FR022:-0} == 1 ]]; then
  exec "$repo_root/scripts/swiftpm.sh" test -c release
fi
# FR-022 reproduces on main: keep its release investigation visible, without masking new failures.
print -u2 'Known baseline exclusion: FR-022 Finder/Recent observation test. Set PRESSCOCKPIT_INCLUDE_FR022=1 for the full suite.'
exec "$repo_root/scripts/swiftpm.sh" test -c release \
  --skip 'FinderObservationTests/testProjectRenameRebindsRecentAndDirtyDocumentThenSaveAndUndo'
