#!/usr/bin/env bash
set -euo pipefail

MODE=""
SOURCE_DIR=""
REMOTE="origin"
REPO_DIR="$(pwd)"
BRANCH="gh-pages"
DOMAIN="refine.gavwu.top"
COMMIT_MESSAGE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="$2"
      shift 2
      ;;
    --source-dir)
      SOURCE_DIR="$2"
      shift 2
      ;;
    --remote)
      REMOTE="$2"
      shift 2
      ;;
    --repo-dir)
      REPO_DIR="$2"
      shift 2
      ;;
    --branch)
      BRANCH="$2"
      shift 2
      ;;
    --domain)
      DOMAIN="$2"
      shift 2
      ;;
    --message)
      COMMIT_MESSAGE="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$MODE" || -z "$SOURCE_DIR" ]]; then
  echo "Usage: $0 --mode <website|release|catalog> --source-dir <dir> [--remote origin] [--repo-dir .] [--branch gh-pages] [--domain refine.gavwu.top] [--message msg]" >&2
  exit 1
fi

if [[ "$MODE" != "website" && "$MODE" != "release" && "$MODE" != "catalog" ]]; then
  echo "❌ Invalid --mode '$MODE'. Must be website, release, or catalog." >&2
  exit 1
fi

if [[ ! -d "$SOURCE_DIR" ]]; then
  echo "❌ --source-dir does not exist: $SOURCE_DIR" >&2
  exit 1
fi

SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
REPO_DIR="$(cd "$REPO_DIR" && pwd)"

if [[ "$REMOTE" == "origin" || ! "$REMOTE" =~ ^(https?://|file://|/|git@) ]]; then
  REMOTE_URL="$(git -C "$REPO_DIR" remote get-url "$REMOTE")"
else
  REMOTE_URL="$REMOTE"
fi

if [[ -z "$COMMIT_MESSAGE" ]]; then
  COMMIT_MESSAGE="chore(gh-pages): update ${MODE} artifacts"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
WORK_DIR="${TMP_DIR}/gh-pages"

GIT_AUTH_ARGS=()
if [[ "$REMOTE_URL" == https://github.com/* ]]; then
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    BASIC_AUTH="$(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 | tr -d '\n')"
    GIT_AUTH_ARGS=(
      -c "http.https://github.com/.extraheader="
      -c "http.https://github.com/.extraheader=AUTHORIZATION: basic ${BASIC_AUTH}"
    )
  else
    EXISTING_HEADER="$(git -C "$REPO_DIR" config --get http.https://github.com/.extraheader 2>/dev/null || true)"
    if [[ -n "$EXISTING_HEADER" ]]; then
      GIT_AUTH_ARGS=(
        -c "http.https://github.com/.extraheader="
        -c "http.https://github.com/.extraheader=${EXISTING_HEADER}"
      )
    fi
  fi
fi

LS_REMOTE_OUT="$(git -C "$TMP_DIR" ${GIT_AUTH_ARGS[@]+"${GIT_AUTH_ARGS[@]}"} ls-remote --heads "$REMOTE_URL" "$BRANCH")"
if [[ -n "$LS_REMOTE_OUT" ]]; then
  git -C "$TMP_DIR" ${GIT_AUTH_ARGS[@]+"${GIT_AUTH_ARGS[@]}"} clone --depth 1 --branch "$BRANCH" "$REMOTE_URL" "$WORK_DIR" >/dev/null
else
  git init "$WORK_DIR" >/dev/null 2>&1
  git -C "$WORK_DIR" checkout --orphan "$BRANCH" >/dev/null 2>&1
  git -C "$WORK_DIR" remote add origin "$REMOTE_URL"
fi

# Always enforce GitHub Pages custom domain and disable Jekyll for _astro/ assets
printf '%s\n' "$DOMAIN" > "${WORK_DIR}/CNAME"
: > "${WORK_DIR}/.nojekyll"

case "$MODE" in
  website)
    rsync -a --delete \
      --exclude='.git/' \
      --exclude='CNAME' \
      --exclude='.nojekyll' \
      --exclude='latest.json' \
      --exclude='install.sh' \
      --exclude='config' \
      --exclude='config/**' \
      "${SOURCE_DIR}/" "${WORK_DIR}/"
    ;;
  release)
    if [[ ! -f "${SOURCE_DIR}/latest.json" || ! -f "${SOURCE_DIR}/install.sh" ]]; then
      echo "❌ release mode requires latest.json and install.sh inside ${SOURCE_DIR}" >&2
      exit 1
    fi
    cp "${SOURCE_DIR}/latest.json" "${WORK_DIR}/latest.json"
    cp "${SOURCE_DIR}/install.sh" "${WORK_DIR}/install.sh"
    ;;
  catalog)
    mkdir -p "${WORK_DIR}/config"
    rsync -a --delete "${SOURCE_DIR}/" "${WORK_DIR}/config/"
    ;;
esac

if [[ -z "$(git -C "$WORK_DIR" config user.name || true)" ]]; then
  git -C "$WORK_DIR" config user.name "github-actions[bot]"
fi
if [[ -z "$(git -C "$WORK_DIR" config user.email || true)" ]]; then
  git -C "$WORK_DIR" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
fi

git -C "$WORK_DIR" add -A
if [[ -z "$(git -C "$WORK_DIR" status --porcelain)" ]]; then
  echo "No gh-pages changes to publish."
  exit 0
fi

git -C "$WORK_DIR" commit -m "$COMMIT_MESSAGE" >/dev/null
git -C "$WORK_DIR" ${GIT_AUTH_ARGS[@]+"${GIT_AUTH_ARGS[@]}"} push origin "HEAD:${BRANCH}" >/dev/null
echo "✅ Published ${MODE} artifacts to ${BRANCH} (${DOMAIN})."
