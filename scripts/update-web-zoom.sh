#!/usr/bin/env bash
# Check a candidate tree before changing the web-zoom branch. Never push or deploy.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
mode=${1:---check}
if (( $# > 1 )); then
  echo "Choose one update mode at a time." >&2
  exit 2
fi
case "$mode" in
  --check|--apply|--preview-main) ;;
  *) echo "Usage: $0 [--check|--apply|--preview-main]" >&2; exit 2 ;;
esac

check_branch() {
  if [[ "$(git branch --show-current)" != web-zoom || -n "$(git status --porcelain)" ]]; then
    echo "Switch to web-zoom and save pending changes before updating." >&2
    exit 1
  fi
}
check_branch
base=$(git rev-parse HEAD)
source_url=https://github.com/onekb/OpenUU.git
if git remote get-url upstream >/dev/null 2>&1; then
  case "$(git remote get-url upstream)" in
    https://github.com/onekb/OpenUU.git|git@github.com:onekb/OpenUU.git) source_url=upstream ;;
  esac
fi
if [[ "$mode" == --preview-main ]]; then
  ref=refs/heads/main
else
  tag=$(gh api repos/onekb/OpenUU/releases/latest --jq .tag_name)
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a stable release tag." >&2; exit 1; }
  ref="refs/tags/$tag"
fi
tmp=$(mktemp -d)
candidate="refs/web-zoom/check-$$-$RANDOM"
trap 'git update-ref -d "$candidate"; rm -rf "$tmp"' EXIT
git fetch --no-tags --no-write-fetch-head "$source_url" "$ref:$candidate"
target=$(git rev-parse "$candidate^{commit}")
echo "Testing $ref ($target)"
web=deploy/cloudflare-worker/public/web
if ! git merge-tree --write-tree "$base" "$target" >"$tmp/merge"; then
  cat "$tmp/merge" >&2
  echo "Merge preview failed. Branch unchanged." >&2
  exit 1
fi
tree=$(head -n 1 "$tmp/merge")
git archive "$tree" "$web" | tar -xf - -C "$tmp"
WEB_DIR="$tmp/$web" python3 scripts/test-web-zoom.py
if git merge-base --is-ancestor "$target" "$base"; then
  echo "Already includes $ref."
elif [[ "$mode" == --apply ]]; then
  check_branch
  [[ "$(git rev-parse HEAD)" == "$base" ]] || { echo "Branch moved. Recheck before merging." >&2; exit 1; }
  git merge --commit --no-edit -m "Merge OpenUU $tag into web-zoom" "$target"
  git merge-base --is-ancestor "$target" HEAD
  echo "Local merge complete. Review before pushing or deploying."
else
  echo "Preview passed. Branch unchanged."
fi
