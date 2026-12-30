#!/usr/bin/env bash
# Refine Unified Desktop E2E Regression Gate (Pre-Release / Scheduled)
#
# Chains:
#   1. Local stable signing certificate check (setup_e2e_cert.sh --check-only)
#   2. Isolated E2E signed build (build_e2e_signed.sh, unless --skip-build)
#   3. Read-only Accessibility preflight (Refine.app --check-tcc)
#   4. L3a cross-process system E2E (RefineTargetFixture + RefineSystemE2E)
#   5. L3b real Chrome + CDP E2E (Scripts/e2e_chrome.py, full 7-scenario matrix)
#   6. Optional L4 semi-automated manual verification (verify_manual_e2e.sh)
#
# Outputs a combined DesktopE2ERunSummary JSON report without secrets or real user text.
# Preserves preflight exit codes: 10, 11, 12, 20, 21.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKIP_MANUAL=0
SKIP_BUILD=0
ROUNDS=1
GATE_MODE="manual-local"
REPORT_PATH="${ROOT}/.build/e2e-reports/latest.json"
APP_PATH="${ROOT}/.build/e2e-signed/Refine.app"
IDENTITY="Refine Local E2E Signing"

usage() {
  cat >&2 <<'EOF'
用法：
  ./Scripts/run_desktop_e2e.sh [--skip-manual] [--skip-build] [--rounds <N>] [--gate-mode <pre-release|scheduled|manual-local>] [--report <path>] [--identity <CN>]
EOF
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-manual) SKIP_MANUAL=1; shift ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --rounds) [[ $# -ge 2 ]] || usage; ROUNDS="$2"; shift 2 ;;
    --gate-mode) [[ $# -ge 2 ]] || usage; GATE_MODE="$2"; shift 2 ;;
    --report) [[ $# -ge 2 ]] || usage; REPORT_PATH="$2"; shift 2 ;;
    --identity) [[ $# -ge 2 ]] || usage; IDENTITY="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "未知参数: $1" >&2; usage ;;
  esac
done

case "$GATE_MODE" in
  pre-release|scheduled|manual-local) ;;
  *) echo "无效的 --gate-mode: $GATE_MODE" >&2; exit 2 ;;
esac

# 1. Check local stable certificate.
"$ROOT/Scripts/setup_e2e_cert.sh" --name "$IDENTITY" --check-only

# 2. Build (or re-verify) isolated E2E-signed Refine.app.
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  "$ROOT/Scripts/build_e2e_signed.sh" --identity "$IDENTITY" --output "$APP_PATH"
elif [[ ! -d "$APP_PATH" ]]; then
  echo "找不到已签名 E2E 包: ${APP_PATH}（请移除 --skip-build）" >&2
  exit 12
fi

# 3. Verify Refine.app itself holds Accessibility (TCC) permission.
TCC_EXIT=0
"$APP_PATH/Contents/MacOS/Refine" --check-tcc || TCC_EXIT=$?
if [[ "$TCC_EXIT" -ne 0 ]]; then
  echo "被测应用 $APP_PATH 尚未获得辅助功能权限。请在「系统设置 → 隐私与安全性 → 辅助功能」勾选后重试。" >&2
  exit "$TCC_EXIT"
fi

# 4. Run L3a cross-process system E2E.
echo "=== Running L3a: RefineSystemE2E ==="
L3A_START_MS=$(python3 -c 'import time; print(f"{time.monotonic()*1000:.2f}")')
L3A_STATUS="passed"
L3A_ERROR=""
if ! (cd "$ROOT" && swift build --product RefineTargetFixture && swift build --product RefineSystemE2E && swift run RefineSystemE2E); then
  L3A_STATUS="failed"
  L3A_ERROR="RefineSystemE2E exited non-zero"
fi
L3A_END_MS=$(python3 -c 'import time; print(f"{time.monotonic()*1000:.2f}")')
L3A_DURATION_MS=$(python3 -c "print(round($L3A_END_MS - $L3A_START_MS, 2))")

# 5. Run L3b real Chrome + CDP E2E (7 scenarios x $ROUNDS).
echo "=== Running L3b: e2e_chrome.py (rounds=$ROUNDS, gate=$GATE_MODE) ==="
L3B_EXIT=0
python3 "$ROOT/Scripts/e2e_chrome.py" \
  --app-path "$APP_PATH" \
  --rounds "$ROUNDS" \
  --gate-mode "$GATE_MODE" \
  --report "$REPORT_PATH" \
  --non-interactive || L3B_EXIT=$?

# 6. Optional L4 semi-automated manual acceptance.
L4_STATUS="skipped"
L4_DURATION_MS=0
L4_ERROR=""
if [[ "$SKIP_MANUAL" -eq 0 ]]; then
  echo "=== Running L4: verify_manual_e2e.sh ==="
  L4_START_MS=$(python3 -c 'import time; print(f"{time.monotonic()*1000:.2f}")')
  if "$ROOT/Scripts/verify_manual_e2e.sh" --expect-delta 1; then
    L4_STATUS="passed"
  else
    L4_STATUS="failed"
    L4_ERROR="verify_manual_e2e.sh exited non-zero"
  fi
  L4_END_MS=$(python3 -c 'import time; print(f"{time.monotonic()*1000:.2f}")')
  L4_DURATION_MS=$(python3 -c "print(round($L4_END_MS - $L4_START_MS, 2))")
fi

# 7. Merge L3a / L4 results into DesktopE2ERunSummary JSON.
if [[ -f "$REPORT_PATH" ]]; then
  python3 - "$REPORT_PATH" "$L3A_STATUS" "$L3A_DURATION_MS" "$L3A_ERROR" "$L4_STATUS" "$L4_DURATION_MS" "$L4_ERROR" <<'PY'
import json, sys
from pathlib import Path

report_path = Path(sys.argv[1])
l3a_status, l3a_dur, l3a_err = sys.argv[2], float(sys.argv[3]), sys.argv[4] or None
l4_status, l4_dur, l4_err = sys.argv[5], float(sys.argv[6]), sys.argv[7] or None

data = json.loads(report_path.read_text(encoding="utf-8"))
scenarios = data.setdefault("scenarios", [])
scenarios.insert(0, {
    "layer": "L3a",
    "name": "system.suite_6_scenarios",
    "status": l3a_status,
    "duration_ms": l3a_dur,
    "metrics": {"expected_scenarios": 6},
    "error": l3a_err,
})
scenarios.append({
    "layer": "L4",
    "name": "manual.teams_and_visual_check",
    "status": l4_status,
    "duration_ms": l4_dur,
    "metrics": {},
    "error": l4_err,
})
if l3a_status == "failed" or l4_status == "failed":
    data["overall_status"] = "failed"
report_path.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
PY
fi

if [[ "$L3B_EXIT" -eq 10 || "$L3B_EXIT" -eq 11 || "$L3B_EXIT" -eq 12 || "$L3B_EXIT" -eq 20 || "$L3B_EXIT" -eq 21 ]]; then
  exit "$L3B_EXIT"
fi
if [[ "$L3A_STATUS" != "passed" || "$L3B_EXIT" -ne 0 || "$L4_STATUS" == "failed" ]]; then
  echo "Desktop E2E gate FAILED (L3a=$L3A_STATUS, L3b_exit=$L3B_EXIT, L4=$L4_STATUS). Report: $REPORT_PATH" >&2
  exit 1
fi
echo "Desktop E2E gate PASSED. Report: $REPORT_PATH"
