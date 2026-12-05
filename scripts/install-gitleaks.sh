#!/bin/zsh
set -euo pipefail
umask 077

repo_root=${0:A:h:h}
build_root=$("$repo_root/scripts/build-directory.sh")
tool_root="$build_root/tools/gitleaks-8.30.1"
checksum=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5
url=https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_darwin_arm64.tar.gz

tools_root="$build_root/tools"
if [[ -e "$tools_root" || -L "$tools_root" ]]; then
    [[ ! -L "$tools_root" && -d "$tools_root" && $(stat -f %u "$tools_root") == $(id -u) && $(stat -f %Lp "$tools_root") == 700 ]] || { print -u2 "Unsafe local tools directory."; exit 1; }
else
    mkdir -m 700 "$tools_root"
fi
if [[ -e "$tool_root" || -L "$tool_root" ]]; then
    [[ ! -L "$tool_root" && -d "$tool_root" && $(stat -f %u "$tool_root") == $(id -u) && $(stat -f %Lp "$tool_root") == 700 ]] || { print -u2 "Unsafe Gitleaks installation directory."; exit 1; }
    [[ -x "$tool_root/gitleaks" && ! -L "$tool_root/gitleaks" ]] || { print -u2 "Existing Gitleaks install is incomplete; inspect it before replacing it."; exit 1; }
    "$tool_root/gitleaks" version | grep -q '8\.30\.1' || { print -u2 "Existing Gitleaks version differs; inspect it before replacing it."; exit 1; }
else
    temp="$build_root/.gitleaks-install-$$"
    archive_tmp="$build_root/.gitleaks-archive-$$.tar.gz"
    [[ ! -e "$archive_tmp" && ! -L "$archive_tmp" ]] || { print -u2 "Temporary archive path already exists; inspect it before retrying."; exit 1; }
    mkdir -m 700 "$temp"
    trap 'rm -rf -- "$temp" "$archive_tmp"' EXIT
    curl --fail --location --silent --show-error "$url" --output "$archive_tmp"
    actual=$(shasum -a 256 "$archive_tmp" | awk '{print $1}')
    [[ "$actual" == "$checksum" ]] || { print -u2 "Gitleaks archive checksum did not match the pinned official digest."; exit 1; }
    tar -xzf "$archive_tmp" -C "$temp" gitleaks LICENSE
    chmod 700 "$temp/gitleaks"
    "$temp/gitleaks" version | grep -q '8\.30\.1' || { print -u2 "Downloaded Gitleaks binary reported the wrong version."; exit 1; }
    mv "$temp" "$tool_root"
    rm -f -- "$archive_tmp"
    trap - EXIT
fi

rules_tmp="$tool_root/.presscockpit-rules.toml.$$"
cat > "$rules_tmp" <<'EOF'
title = "PressCockpit local secret scan"

[extend]
useDefault = true
EOF
chmod 400 "$rules_tmp"
if [[ -e "$tool_root/presscockpit-rules.toml" || -L "$tool_root/presscockpit-rules.toml" ]]; then
    cmp -s "$rules_tmp" "$tool_root/presscockpit-rules.toml" || { rm -f "$rules_tmp"; print -u2 "Existing trusted-rules file differs; inspect it before replacing it."; exit 1; }
    rm -f "$rules_tmp"
else
    mv "$rules_tmp" "$tool_root/presscockpit-rules.toml"
fi

print "Installed pinned local Gitleaks 8.30.1 with built-in rules."
