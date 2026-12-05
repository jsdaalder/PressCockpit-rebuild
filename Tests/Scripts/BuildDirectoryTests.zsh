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

print "Build-directory checks passed (create, reuse, unsafe permissions, symlink, parent, SwiftPM reuse and cache refusal)."
