#!/bin/zsh
set -euo pipefail

repo_root=${1:-${0:A:h:h}}
cd "$repo_root"
hooks_dir=$(git rev-parse --git-path hooks)

if [[ -L "$hooks_dir" ]]; then
    print -u2 "Git hooks directory is a symlink; no hooks were changed."
    exit 1
fi

if git config --local --get core.hooksPath >/dev/null 2>&1; then
    print -u2 "Existing core.hooksPath is configured; no hook settings were changed. Add .githooks/pre-commit and .githooks/pre-push to that setup yourself."
    exit 1
fi

for hook in pre-commit pre-push; do
    target="$hooks_dir/$hook"
    if [[ -e "$target" || -L "$target" ]]; then
        print -u2 "Existing $hook hook found at $target; no hooks were changed. Preserve and compose it manually with .githooks/$hook."
        exit 1
    fi
done

mkdir -p "$hooks_dir"
[[ -d "$hooks_dir" && ! -L "$hooks_dir" ]] || { print -u2 "Unsafe Git hooks directory; no hooks were changed."; exit 1; }
for hook in pre-commit pre-push; do
    wrapper="$hooks_dir/$hook"
    printf '%s\n' '#!/bin/zsh' 'set -euo pipefail' 'repo_root=$(git rev-parse --show-toplevel)' "exec \"\$repo_root/.githooks/$hook\" \"\$@\"" > "$wrapper"
    chmod 700 "$wrapper"
done

print "Installed repository-local pre-commit and pre-push hooks."
