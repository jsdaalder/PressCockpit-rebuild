#!/bin/zsh
set -euo pipefail
umask 077

fail() { print -u2 -- "PressCockpit build directory: $*"; exit 1; }
build_root=${1:-"$HOME/Library/Caches/PressCockpit"}
uid=$(id -u)

[[ "$build_root" == /* ]] || fail "path must be absolute."
[[ "$build_root" != *$'\n'* ]] || fail "path contains a newline."

check_chain() {
    local dirpath=$1 owner mode bits
    [[ ! -L "$dirpath" ]] || fail "symlinks are not allowed: $dirpath"
    [[ -d "$dirpath" ]] || fail "not a directory: $dirpath"
    owner=$(stat -f %u "$dirpath") || fail "cannot inspect ownership: $dirpath"
    [[ "$owner" == "$uid" || "$owner" == 0 ]] || fail "unsafe owner: $dirpath"
    mode=$(stat -f %Lp "$dirpath") || fail "cannot inspect permissions: $dirpath"
    bits=$(( 8#$mode & 8#022 ))
    [[ $bits -eq 0 ]] || fail "group or other users can write: $dirpath"
}

parent=${build_root:h}
[[ -d "$parent" ]] || fail "parent directory must already exist: $parent"
cursor=$parent
while [[ "$cursor" != "/" ]]; do
    check_chain "$cursor"
    cursor=${cursor:h}
done

if [[ -e "$build_root" || -L "$build_root" ]]; then
    check_chain "$build_root"
else
    mkdir -m 700 "$build_root" || fail "could not create private directory."
    check_chain "$build_root"
fi

mode=$(stat -f %Lp "$build_root") || fail "cannot inspect permissions: $build_root"
[[ $(( 8#$mode & 8#777 )) -eq 8#700 ]] || fail "directory must have mode 700: $build_root"

print -r -- "$build_root"
