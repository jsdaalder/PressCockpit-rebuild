#!/bin/zsh
set -euo pipefail

repo_root=${0:A:h:h:h}
temp_parent=${TMPDIR:-/tmp}
temp_parent=$(cd -P "$temp_parent" && pwd -P)
test_root=$(mktemp -d "$temp_parent/presscockpit-build-dir.XXXXXXXX")
trap 'rm -rf -- "$test_root"' EXIT
chmod 700 "$test_root"
helper="$repo_root/scripts/build-directory.sh"

created="$test_root/cache/PressCockpit"
mkdir -m 700 "$test_root/cache"
[[ $("$helper" "$created") == "$created" ]]
[[ $(stat -f %Lp "$created") == 700 ]]
[[ $("$helper" "$created") == "$created" ]]

chmod 755 "$created"
if "$helper" "$created" >/dev/null 2>&1; then
    print -u2 "Accepted a group/world-accessible build directory."
    exit 1
fi
chmod 700 "$created"

mkdir -m 700 "$test_root/target"
ln -s "$test_root/target" "$test_root/cache/PressCockpit-link"
if "$helper" "$test_root/cache/PressCockpit-link" >/dev/null 2>&1; then
    print -u2 "Accepted a build-directory symlink."
    exit 1
fi
[[ -d "$test_root/target" && -z "$(ls -A "$test_root/target")" ]]

chmod 777 "$test_root/cache"
if "$helper" "$test_root/cache/new-build" >/dev/null 2>&1; then
    print -u2 "Accepted an unsafe parent directory."
    exit 1
fi
[[ ! -e "$test_root/cache/new-build" ]]

shim="$test_root/shim"
mkdir -m 700 "$shim"
cat > "$shim/swift" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SWIFT_SHIM_LOG"
exit 0
EOF
chmod 700 "$shim/swift"
test_home="$test_root/test-home"
mkdir -m 700 -p "$test_home/Library/Caches"
log="$test_root/swift-calls"
HOME="$test_home" PATH="$shim:$PATH" SWIFT_SHIM_LOG="$log" "$repo_root/scripts/swiftpm.sh" build
chmod 755 "$test_home/Library/Caches/PressCockpit/swiftpm"
HOME="$test_home" PATH="$shim:$PATH" SWIFT_SHIM_LOG="$log" "$repo_root/scripts/swiftpm.sh" build
[[ $(wc -l < "$log" | tr -d ' ') == 2 ]]
[[ -d "$test_home/Library/Caches/PressCockpit/modules" && $(stat -f %Lp "$test_home/Library/Caches/PressCockpit/modules") == 700 ]]

link_home="$test_root/link-home"
mkdir -m 700 -p "$link_home/Library/Caches/PressCockpit" "$test_root/outside"
ln -s "$test_root/outside" "$link_home/Library/Caches/PressCockpit/modules"
if HOME="$link_home" PATH="$shim:$PATH" SWIFT_SHIM_LOG="$log" "$repo_root/scripts/swiftpm.sh" build >/dev/null 2>&1; then
    print -u2 "SwiftPM wrapper accepted a symlinked module cache."
    exit 1
fi
[[ $(wc -l < "$log" | tr -d ' ') == 2 && -z "$(ls -A "$test_root/outside")" ]]

fake_bin="$test_root/fake-bin"
mkdir -m 700 "$fake_bin"
cat > "$shim/swift" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SWIFT_SHIM_LOG"
for argument in "$@"; do
    if [ "$argument" = "--show-bin-path" ]; then
        printf '%s\n' "$FAKE_BIN_DIR"
        exit 0
    fi
done
mkdir -p "$FAKE_BIN_DIR"
printf 'fake app executable\n' > "$FAKE_BIN_DIR/PressCockpitEditor"
chmod 600 "$FAKE_BIN_DIR/PressCockpitEditor"
EOF
chmod 700 "$shim/swift"
cat > "$shim/codesign" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$CODESIGN_SHIM_LOG"
EOF
cat > "$shim/open" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$OPEN_SHIM_LOG"
EOF
chmod 700 "$shim/codesign" "$shim/open"
launcher_home="$test_root/launcher-home"
mkdir -m 700 -p "$launcher_home/Library/Caches"
launcher_swift_log="$test_root/launcher-swift-calls"
codesign_log="$test_root/codesign-calls"
open_log="$test_root/open-calls"
run_launcher() {
    HOME="$launcher_home" PATH="$shim:$PATH" \
        SWIFT_SHIM_LOG="$launcher_swift_log" FAKE_BIN_DIR="$fake_bin" \
        CODESIGN_SHIM_LOG="$codesign_log" OPEN_SHIM_LOG="$open_log" \
        "$repo_root/scripts/run-editor.sh" "$@"
}
run_launcher --fixture-arg
app_bundle="$launcher_home/Library/Caches/PressCockpit/PressCockpit Editor.app"
[[ -f "$app_bundle/Contents/Info.plist" && -f "$app_bundle/Contents/MacOS/PressCockpitEditor" ]]
[[ $(stat -f %Lp "$app_bundle") == 700 && $(stat -f %Lp "$app_bundle/Contents/MacOS/PressCockpitEditor") == 600 ]]
run_launcher --second-run
[[ $(wc -l < "$open_log" | tr -d ' ') == 2 && $(wc -l < "$codesign_log" | tr -d ' ') == 2 ]]
grep -q -- '--args --fixture-arg' "$open_log"

symlink_home="$test_root/symlink-launcher-home"
mkdir -m 700 -p "$symlink_home/Library/Caches/PressCockpit" "$test_root/app-target"
ln -s "$test_root/app-target" "$symlink_home/Library/Caches/PressCockpit/PressCockpit Editor.app"
if HOME="$symlink_home" PATH="$shim:$PATH" SWIFT_SHIM_LOG="$launcher_swift_log" \
    FAKE_BIN_DIR="$fake_bin" CODESIGN_SHIM_LOG="$codesign_log" OPEN_SHIM_LOG="$open_log" \
    "$repo_root/scripts/run-editor.sh" >/dev/null 2>&1; then
    print -u2 "Launcher accepted a symlinked app bundle."
    exit 1
fi
[[ -z "$(ls -A "$test_root/app-target")" ]]
[[ $(wc -l < "$open_log" | tr -d ' ') == 2 && $(wc -l < "$codesign_log" | tr -d ' ') == 2 ]]

print "Build-directory checks passed (create, reuse, unsafe permissions, symlinks, parent, SwiftPM and launcher safety)."
