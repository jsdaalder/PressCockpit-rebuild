#!/bin/zsh
set -euo pipefail
umask 077

repo_root=${0:A:h:h:h}
scanner="$HOME/Library/Caches/PressCockpit/tools/gitleaks-8.30.1/gitleaks"
rules="$HOME/Library/Caches/PressCockpit/tools/gitleaks-8.30.1/presscockpit-rules.toml"
[[ -x "$scanner" && -f "$rules" ]] || { print -u2 "Install pinned Gitleaks before this integration test."; exit 1; }
temp_parent=${TMPDIR:-/tmp}
temp_parent=$(cd -P "$temp_parent" && pwd -P)
test_root=$(mktemp -d "$temp_parent/presscockpit-gitleaks.XXXXXXXX")
trap 'rm -rf -- "$test_root"' EXIT
chmod 700 "$test_root"
test_repo="$test_root/repository"
mkdir -m 700 "$test_repo"
git -C "$test_repo" init -q
git -C "$test_repo" config user.name "Synthetic Tester"
git -C "$test_repo" config user.email "synthetic@example.invalid"
printf 'safe\n' > "$test_repo/sample.txt"
git -C "$test_repo" add sample.txt
git -C "$test_repo" commit -qm baseline
baseline=$(git -C "$test_repo" rev-parse HEAD)
test_key='export BUNDLE_ENTERPRISE__CONTRIBSYS__COM=cafebabe:'"deadbeef"

printf '%s\n' "$test_key" > "$test_repo/sample.txt"
git -C "$test_repo" add sample.txt
printf 'safe worktree\n' > "$test_repo/sample.txt"
output=$(cd "$test_repo" && "$repo_root/.githooks/pre-commit" 2>&1 || true)
[[ "$output" != *"$test_key"* && "$output" == *"leaks found"* ]] || { safe_output=${output//$test_key/[REDACTED]}; print -u2 "Pinned Gitleaks did not reject staged bytes with redacted output: $safe_output"; exit 1; }

git -C "$test_repo" add sample.txt
git -C "$test_repo" commit -qm clean
printf '%s\n' "$test_key" > "$test_repo/sample.txt"
git -C "$test_repo" commit -qam secret-added
printf 'safe after removal\n' > "$test_repo/sample.txt"
git -C "$test_repo" commit -qam secret-removed
head=$(git -C "$test_repo" rev-parse HEAD)
zeros=0000000000000000000000000000000000000000
output=$(cd "$test_repo" && print -r -- "refs/heads/synthetic $head refs/heads/synthetic $zeros" | "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" != *"$test_key"* && "$output" == *"leaks found"* ]] || { print -u2 "Pinned Gitleaks missed removed secret history or exposed it in output."; exit 1; }

git -C "$test_repo" tag -a synthetic-tag -m "$test_key" "$baseline"
tag=$(git -C "$test_repo" rev-parse refs/tags/synthetic-tag)
output=$(cd "$test_repo" && print -r -- "refs/tags/synthetic-tag $tag refs/tags/synthetic-tag $zeros" | "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" != *"$test_key"* && "$output" == *"leaks found"* ]] || { print -u2 "Pinned Gitleaks missed the annotated tag or exposed it in output."; exit 1; }

git -C "$test_repo" tag -a nested-tag -m 'outer annotation' synthetic-tag
nested_tag=$(git -C "$test_repo" rev-parse refs/tags/nested-tag)
output=$(cd "$test_repo" && print -r -- "refs/tags/nested-tag $nested_tag refs/tags/nested-tag $zeros" | "$repo_root/.githooks/pre-push" 2>&1 || true)
[[ "$output" != *"$test_key"* && "$output" == *"leaks found"* ]] || { print -u2 "Pinned Gitleaks missed a nested annotated tag or exposed it in output."; exit 1; }

print "Pinned Gitleaks checks passed (8.30.1, staged content, removed history, nested tags, redacted output)."
