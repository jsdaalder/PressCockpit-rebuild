#!/bin/zsh
set -euo pipefail
umask 077

repo_root=${0:A:h:h:h}
temp_parent=${TMPDIR:-/tmp}
temp_parent=$(cd -P "$temp_parent" && pwd -P)
test_root=$(mktemp -d "$temp_parent/presscockpit-hooks.XXXXXXXX")
trap 'rm -rf -- "$test_root"' EXIT
chmod 700 "$test_root"
home="$test_root/home"
tool_root="$home/Library/Caches/PressCockpit/tools/gitleaks-8.30.1"
mkdir -m 700 -p "$tool_root"
cat > "$tool_root/gitleaks" <<'EOF'
#!/bin/zsh
set -euo pipefail
if [[ "$1" == version ]]; then print "gitleaks version 8.30.1"; exit 0; fi
mode=$1
shift
if [[ "$mode" == stdin ]]; then
    if grep -F 'SYNTHETIC_GITLEAKS_TEST_SECRET' >/dev/null ; then print "finding: [REDACTED]"; exit 1; fi
    exit 0
fi
repo=$argv[-1]
log_opts=
staged=false
while (( $# )); do
    case "$1" in
        --staged) staged=true ;;
        --log-opts=*) log_opts=${1#--log-opts=} ;;
    esac
    shift
done
if [[ "$staged" == true ]]; then
    if git -C "$repo" diff --cached --unified=0 | grep -F 'SYNTHETIC_GITLEAKS_TEST_SECRET' >/dev/null; then print "finding: [REDACTED]"; exit 1; fi
else
    if git -C "$repo" log -p $=log_opts | grep -F 'SYNTHETIC_GITLEAKS_TEST_SECRET' >/dev/null; then print "finding: [REDACTED]"; exit 1; fi
fi
EOF
chmod 700 "$tool_root/gitleaks"
cat > "$tool_root/presscockpit-rules.toml" <<'EOF'
title = "synthetic test"
[extend]
useDefault = true
EOF
chmod 400 "$tool_root/presscockpit-rules.toml"

work="$test_root/repository"
mkdir -m 700 "$work"
git -C "$work" init -q
git -C "$work" config user.name "Synthetic Tester"
git -C "$work" config user.email "synthetic@example.invalid"
printf 'clean\n' > "$work/sample.txt"
git -C "$work" add sample.txt
git -C "$work" commit -qm baseline
baseline=$(git -C "$work" rev-parse HEAD)

printf 'SYNTHETIC_GITLEAKS_TEST_SECRET\n' > "$work/sample.txt"
git -C "$work" add sample.txt
printf 'clean worktree\n' > "$work/sample.txt"
output=$(cd "$work" && HOME="$home" "$repo_root/.githooks/pre-commit" 2>&1 || true)
[[ "$output" == *"[REDACTED]"* && "$output" != *"SYNTHETIC_GITLEAKS_TEST_SECRET"* ]] || { print -u2 "Pre-commit did not scan staged bytes with redacted output."; exit 1; }

printf 'clean staged version\n' > "$work/sample.txt"
git -C "$work" add sample.txt
printf 'SYNTHETIC_GITLEAKS_TEST_SECRET\n' > "$work/sample.txt"
(cd "$work" && HOME="$home" "$repo_root/.githooks/pre-commit")
git -C "$work" commit -qm clean-index

printf 'SYNTHETIC_GITLEAKS_TEST_SECRET\n' > "$work/sample.txt"
git -C "$work" commit -qam secret-added
printf 'clean again\n' > "$work/sample.txt"
git -C "$work" commit -qam secret-removed
head=$(git -C "$work" rev-parse HEAD)
zeros=0000000000000000000000000000000000000000
output=$(cd "$work" && print -r -- "refs/heads/audit $head refs/heads/audit $zeros" | HOME="$home" "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" == *"[REDACTED]"* && "$output" != *"SYNTHETIC_GITLEAKS_TEST_SECRET"* ]] || { print -u2 "Pre-push missed a secret later removed from a new branch. Hook output: $output"; exit 1; }
output=$(cd "$work" && print -r -- "refs/heads/audit $head refs/heads/audit $baseline" | HOME="$home" "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" == *"[REDACTED]"* ]] || { print -u2 "Pre-push missed an outgoing commit range."; exit 1; }

git -C "$work" tag -a synthetic-tag -m 'SYNTHETIC_GITLEAKS_TEST_SECRET' "$head"
tag=$(git -C "$work" rev-parse refs/tags/synthetic-tag)
input="refs/heads/clean $head refs/heads/clean $head
refs/tags/synthetic-tag $tag refs/tags/synthetic-tag $zeros"
output=$(cd "$work" && print -r -- "$input" | HOME="$home" "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" == *"[REDACTED]"* && "$output" != *"SYNTHETIC_GITLEAKS_TEST_SECRET"* ]] || { print -u2 "Pre-push missed an annotated tag message or a later outgoing ref."; exit 1; }

missing_home="$test_root/missing-home"
output=$(cd "$work" && print -r -- "refs/heads/audit $head refs/heads/audit $zeros" | HOME="$missing_home" "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" == *"Secret scan blocked"* ]] || { print -u2 "Pre-push did not fail closed when Gitleaks was unavailable."; exit 1; }

hooks_repo="$test_root/hooks-repo"
mkdir -m 700 "$hooks_repo"
git -C "$hooks_repo" init -q
"$repo_root/scripts/install-hooks.sh" "$hooks_repo" >/dev/null
[[ -x "$hooks_repo/.git/hooks/pre-commit" && -x "$hooks_repo/.git/hooks/pre-push" ]]
if "$repo_root/scripts/install-hooks.sh" "$hooks_repo" >/dev/null 2>&1; then
    print -u2 "Hook setup replaced an already installed hook."
    exit 1
fi

preserved_repo="$test_root/preserved-repo"
mkdir -m 700 "$preserved_repo"
git -C "$preserved_repo" init -q
printf '#!/bin/sh\nexit 0\n' > "$preserved_repo/.git/hooks/pre-commit"
chmod 700 "$preserved_repo/.git/hooks/pre-commit"
if "$repo_root/scripts/install-hooks.sh" "$preserved_repo" >/dev/null 2>&1; then
    print -u2 "Hook setup replaced an existing custom hook."
    exit 1
fi
[[ $(cat "$preserved_repo/.git/hooks/pre-commit") == $'#!/bin/sh\nexit 0' ]]

print "Secret-hook checks passed (staged index, worktree mismatch, removed history, ref ranges, tags, fail closed, hook preservation)."
