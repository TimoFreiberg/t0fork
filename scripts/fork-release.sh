#!/usr/bin/env bash
set -euo pipefail

# Rebase this fork onto the latest upstream stable release (pausing on conflict),
# push branch + tag to trigger GitHub Actions, watch CI, and if only the macOS
# CI job fails/times out, build the macOS arm64 CLI + Desktop DMG locally (when
# running on an Apple Silicon Mac) and publish the complete GitHub Release.
#
# Usage:
#   ./scripts/fork-release.sh [tag] [--no-rebase] [--local-mac-only] [--run-id <ci-run-id>]

UPSTREAM_REPO="${T3CODE_UPSTREAM_REPO:-pingdotgg/t3code}"
FORK_REPO="${T3CODE_FORK_REPO:-TimoFreiberg/t3code}"
FORK_BRANCH="${T3CODE_FORK_BRANCH:-tfreiberg/fork}"

TAG=""
NO_REBASE=false
LOCAL_MAC_ONLY=false
RUN_ID_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-rebase) NO_REBASE=true; shift ;;
    --local-mac-only) LOCAL_MAC_ONLY=true; shift ;;
    --run-id)
      RUN_ID_OVERRIDE="${2:-}"
      shift 2
      ;;
    -h|--help)
      sed -n '4,11p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "Unknown flag: $1" >&2
      exit 1
      ;;
    *)
      if [[ -z "$TAG" ]]; then
        TAG="$1"
        shift
      else
        echo "Unexpected argument: $1" >&2
        exit 1
      fi
      ;;
  esac
done

for cmd in git gh jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
done

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Working tree is not clean. Commit or stash changes before running fork-release.sh." >&2
  exit 1
fi

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$CURRENT_BRANCH" != "$FORK_BRANCH" ]]; then
  echo "Current branch is '$CURRENT_BRANCH' (expected '$FORK_BRANCH'). Switch branches or set T3CODE_FORK_BRANCH." >&2
  exit 1
fi

if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "https://github.com/${UPSTREAM_REPO}.git"
fi

if [[ -z "$TAG" ]]; then
  echo "Checking latest stable release on ${UPSTREAM_REPO}..."
  TAG="$(gh release list --repo "$UPSTREAM_REPO" --exclude-pre-releases --limit 1 --json tagName --jq '.[0].tagName')"
fi

if [[ -z "$TAG" || "$TAG" == "null" ]]; then
  echo "Could not resolve target release tag." >&2
  exit 1
fi

VERSION="${TAG#v}"
UPSTREAM_REF="refs/tags/upstream-${TAG}"
echo "Target release: ${TAG} (version ${VERSION})"

if [[ "$NO_REBASE" == "false" && "$LOCAL_MAC_ONLY" == "false" ]]; then
  echo "Fetching ${TAG} from upstream..."
  git fetch upstream "refs/tags/${TAG}:${UPSTREAM_REF}" --force

  if git merge-base --is-ancestor "$UPSTREAM_REF" HEAD; then
    echo "Branch '${FORK_BRANCH}' is already on top of ${TAG}."
  else
    echo "Rebasing '${FORK_BRANCH}' onto ${TAG}..."
    if ! git rebase "$UPSTREAM_REF"; then
      echo "" >&2
      echo "Rebase onto ${TAG} paused due to conflicts." >&2
      echo "Resolve the conflicts, run 'git rebase --continue', then resume with:" >&2
      echo "  ./scripts/fork-release.sh ${TAG} --no-rebase" >&2
      exit 1
    fi
  fi
fi

LOCAL_BUILD_TMP_DIR=""
cleanup_local_build() {
  if [[ -n "$LOCAL_BUILD_TMP_DIR" ]]; then
    rm -rf "$LOCAL_BUILD_TMP_DIR"
  fi
  # update-release-package-versions.ts edits package.json files in place; restore tracked files.
  git checkout -- . >/dev/null 2>&1 || true
}

build_and_publish_local_mac() {
  local run_id="$1"
  local os arch
  os="$(uname -s)"
  arch="$(uname -m)"

  if [[ "$os" != "Darwin" || "$arch" != "arm64" ]]; then
    echo "macOS CI did not succeed, and this host is ${os}/${arch} (not macOS arm64) — skipping local macOS build." >&2
    return 1
  fi

  for tool in pnpm node cargo; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "Local macOS build requires '$tool' on PATH." >&2
      return 1
    fi
  done

  LOCAL_BUILD_TMP_DIR="$(mktemp -d)"
  local tmp_dir="$LOCAL_BUILD_TMP_DIR"
  trap cleanup_local_build EXIT

  export PATH="$REPO_ROOT/node_modules/.bin:$PATH"

  echo "Building macOS arm64 CLI + Desktop DMG locally for ${TAG}..."
  pnpm install --frozen-lockfile
  node scripts/update-release-package-versions.ts "$VERSION"
  T3CODE_TELEMETRY_CHANNEL=dev pnpm run build:desktop:bundle

  cargo build --locked --release \
    --manifest-path native/resource-monitor/Cargo.toml \
    --target aarch64-apple-darwin

  mkdir -p "$tmp_dir/cli-resource-monitor/darwin-arm64" "$tmp_dir/release-cli" "$tmp_dir/release-desktop" "$tmp_dir/assets"
  cp native/resource-monitor/target/aarch64-apple-darwin/release/t3-resource-monitor \
    "$tmp_dir/cli-resource-monitor/darwin-arm64/t3-resource-monitor"

  T3CODE_TELEMETRY_CHANNEL=dev node apps/server/scripts/cli.ts build-exe --verbose
  node scripts/build-cli-archive.ts \
    --platform mac \
    --arch arm64 \
    --version "$VERSION" \
    --resource-monitor-dir "$tmp_dir/cli-resource-monitor" \
    --output-dir "$tmp_dir/release-cli"
  node scripts/smoke-cli-archive.ts --archive "$tmp_dir/release-cli"/* --expect-version "$VERSION"

  T3CODE_DESKTOP_SIGNED=false pnpm run dist:desktop:artifact \
    --platform mac \
    --target dmg \
    --arch arm64 \
    --build-version "$VERSION" \
    --skip-build \
    --output-dir "$tmp_dir/release-desktop"

  if [[ -n "$run_id" ]]; then
    echo "Downloading Linux CLI artifacts from CI run ${run_id}..."
    gh run download "$run_id" \
      --repo "$FORK_REPO" \
      -n cli-linux-x64 \
      -n cli-linux-arm64 \
      -D "$tmp_dir/ci"
    mv "$tmp_dir"/ci/cli-*/* "$tmp_dir/assets/"
  fi

  mv "$tmp_dir"/release-cli/* "$tmp_dir/assets/"
  mv "$tmp_dir"/release-desktop/*.dmg "$tmp_dir/assets/"

  if [[ -n "$run_id" ]]; then
    (cd "$tmp_dir/assets" && shasum -a 256 * > SHA256SUMS.txt && ls -lh)
  else
    ls -lh "$tmp_dir/assets"
  fi

  echo "Publishing ${TAG} release assets to ${FORK_REPO}..."
  if gh release view "$TAG" --repo "$FORK_REPO" >/dev/null 2>&1; then
    gh release upload "$TAG" "$tmp_dir/assets"/* --repo "$FORK_REPO" --clobber
  else
    gh release create "$TAG" "$tmp_dir/assets"/* \
      --repo "$FORK_REPO" \
      --title "T3 Code ${TAG} (fork)" \
      --notes "Fork release built from ${TAG} with custom patches." \
      --latest
  fi

  echo "Release published: https://github.com/${FORK_REPO}/releases/tag/${TAG}"
}

if [[ "$LOCAL_MAC_ONLY" == "true" ]]; then
  build_and_publish_local_mac "$RUN_ID_OVERRIDE"
  exit 0
fi

echo "Pushing '${FORK_BRANCH}' and tag '${TAG}' to origin..."
git push --force-with-lease -u origin "$FORK_BRANCH"
git tag -f "$TAG" HEAD
git push --force origin "$TAG"

HEAD_SHA="$(git rev-parse HEAD)"
echo "Waiting for 'Fork Release' workflow run for ${HEAD_SHA:0:10}..."
RUN_ID=""
for _ in $(seq 1 20); do
  RUN_ID="$(gh run list --repo "$FORK_REPO" --workflow "Fork Release" --commit "$HEAD_SHA" --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
  if [[ -n "$RUN_ID" ]]; then
    break
  fi
  sleep 3
done

if [[ -z "$RUN_ID" ]]; then
  echo "Could not find a 'Fork Release' workflow run for commit ${HEAD_SHA}." >&2
  exit 1
fi

echo "Watching CI run ${RUN_ID}: https://github.com/${FORK_REPO}/actions/runs/${RUN_ID}"
if gh run watch "$RUN_ID" --repo "$FORK_REPO" -i 30 --exit-status; then
  echo "CI succeeded! Release is live: https://github.com/${FORK_REPO}/releases/tag/${TAG}"
  exit 0
fi

echo "CI run ${RUN_ID} did not succeed; inspecting job results..."
JOBS_JSON="$(gh run view "$RUN_ID" --repo "$FORK_REPO" --json jobs)"
BUNDLE_OK="$(jq -r '[.jobs[] | select(.name == "Build JS bundle")][0].conclusion == "success"' <<<"$JOBS_JSON")"
LINUX_X64_OK="$(jq -r '[.jobs[] | select(.name == "Build Linux CLI (x64)")][0].conclusion == "success"' <<<"$JOBS_JSON")"
LINUX_ARM64_OK="$(jq -r '[.jobs[] | select(.name == "Build Linux CLI (arm64)")][0].conclusion == "success"' <<<"$JOBS_JSON")"
MAC_CONCLUSION="$(jq -r '[.jobs[] | select(.name == "Build macOS arm64 (CLI + Desktop)")][0].conclusion // "unknown"' <<<"$JOBS_JSON")"

if [[ "$BUNDLE_OK" == "true" && "$LINUX_X64_OK" == "true" && "$LINUX_ARM64_OK" == "true" && "$MAC_CONCLUSION" != "success" ]]; then
  echo "JS bundle and Linux CLI jobs passed; only macOS CI failed (${MAC_CONCLUSION}). Falling back to local macOS build..."
  build_and_publish_local_mac "$RUN_ID"
  exit 0
fi

echo "Non-macOS CI job(s) failed — not running local macOS fallback. Inspect:" >&2
echo "  https://github.com/${FORK_REPO}/actions/runs/${RUN_ID}" >&2
jq -r '.jobs[] | "  \(.conclusion // .status)\t\(.name)"' <<<"$JOBS_JSON" >&2
exit 1
