#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUBLISH_SCRIPT="${SCRIPT_DIR}/publish_gh_pages.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

BARE_REMOTE="${TMP_ROOT}/remote.git"
git init --bare "$BARE_REMOTE" >/dev/null 2>&1

RELEASE_DIR="${TMP_ROOT}/release"
CATALOG_DIR="${TMP_ROOT}/catalog"
WEBSITE_DIR="${TMP_ROOT}/website"
VERIFY_DIR="${TMP_ROOT}/verify"

mkdir -p "$RELEASE_DIR" "$CATALOG_DIR" "${WEBSITE_DIR}/_astro"

printf '{"version":"1.0.0"}\n' > "${RELEASE_DIR}/latest.json"
printf '#!/usr/bin/env bash\necho install\n' > "${RELEASE_DIR}/install.sh"

printf '{"catalogVersion":"2026-12-16"}\n' > "${CATALOG_DIR}/models-catalog.json"
printf '{"catalogVersion":"2026-12-16"}\n' > "${CATALOG_DIR}/pricing-catalog.json"

printf '<html><body>Refine v1</body></html>\n' > "${WEBSITE_DIR}/index.html"
printf 'console.log("refine");\n' > "${WEBSITE_DIR}/_astro/app.js"

# 1. Publish release artifacts first
"$PUBLISH_SCRIPT" --mode release --source-dir "$RELEASE_DIR" --remote "$BARE_REMOTE" --message "test: release 1"

# 2. Publish catalog artifacts
"$PUBLISH_SCRIPT" --mode catalog --source-dir "$CATALOG_DIR" --remote "$BARE_REMOTE" --message "test: catalog 1"

# 3. Publish website (uses rsync --delete, must preserve release + catalog + CNAME + .nojekyll)
"$PUBLISH_SCRIPT" --mode website --source-dir "$WEBSITE_DIR" --remote "$BARE_REMOTE" --message "test: website 1"

# 4. Idempotent re-run of website should exit 0 with no changes
OUT_IDEMPOTENT="$("$PUBLISH_SCRIPT" --mode website --source-dir "$WEBSITE_DIR" --remote "$BARE_REMOTE" --message "test: website noop")"
if [[ "$OUT_IDEMPOTENT" != *"No gh-pages changes to publish."* ]]; then
  echo "❌ Expected idempotent no-op message, got: $OUT_IDEMPOTENT" >&2
  exit 1
fi

# 5. Update release artifacts without touching website or catalog
printf '{"version":"1.0.1"}\n' > "${RELEASE_DIR}/latest.json"
"$PUBLISH_SCRIPT" --mode release --source-dir "$RELEASE_DIR" --remote "$BARE_REMOTE" --message "test: release 2"

git clone --depth 1 --branch gh-pages "$BARE_REMOTE" "$VERIFY_DIR" >/dev/null 2>&1

for required in \
  "CNAME" \
  ".nojekyll" \
  "index.html" \
  "_astro/app.js" \
  "latest.json" \
  "install.sh" \
  "config/models-catalog.json" \
  "config/pricing-catalog.json"
do
  if [[ ! -e "${VERIFY_DIR}/${required}" ]]; then
    echo "❌ Missing expected file in gh-pages: ${required}" >&2
    exit 1
  fi
done

if [[ "$(cat "${VERIFY_DIR}/CNAME")" != "refine.gavwu.top" ]]; then
  echo "❌ Unexpected CNAME content" >&2
  exit 1
fi

if ! grep -q '"1.0.1"' "${VERIFY_DIR}/latest.json"; then
  echo "❌ latest.json was not updated to 1.0.1" >&2
  exit 1
fi

# 6. Invalid remote must fail immediately at ls-remote instead of creating an orphan branch
if "$PUBLISH_SCRIPT" --mode release --source-dir "$RELEASE_DIR" --remote "${TMP_ROOT}/does-not-exist.git" --message "test: bad remote" >/dev/null 2>&1; then
  echo "❌ Expected failure for non-existent remote" >&2
  exit 1
fi

# 7. Running from a repo with a pre-existing GitHub extraheader succeeds cleanly
CHECKOUT_SIM="${TMP_ROOT}/checkout-sim"
git init "$CHECKOUT_SIM" >/dev/null 2>&1
git -C "$CHECKOUT_SIM" remote add origin "$BARE_REMOTE"
git -C "$CHECKOUT_SIM" config http.https://github.com/.extraheader "AUTHORIZATION: basic ZHVtbXk="
printf '{"version":"1.0.2"}\n' > "${RELEASE_DIR}/latest.json"
"$PUBLISH_SCRIPT" --mode release --source-dir "$RELEASE_DIR" --repo-dir "$CHECKOUT_SIM" --remote origin --message "test: extraheader repo"

echo "✅ test_publish_gh_pages.sh passed!"
