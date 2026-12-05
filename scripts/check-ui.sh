#!/bin/zsh
set -euo pipefail
repo_root=${0:A:h:h}
# Whole-app adoption follows the reference review. Enforce roles in adopted reference code now.
awk '
  /NSColor\((srgb|calibrated|device)|\.(systemFont|boldSystemFont|monospacedSystemFont)\(ofSize:/ {
    print FILENAME ":" FNR ": use a WorkspaceAppearance role: " $0
    failures++
  }
  END { if (failures) exit 1 }
' "$repo_root/Sources/PressCockpitEditor/WorkspaceComponents.swift" \
  "$repo_root/Experiments/2026-12-05-design-system/DesignPreview.swift"
exec "$repo_root/scripts/run-design-preview.sh" --check
