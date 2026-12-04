#!/usr/bin/env bash
# ==============================================================================
# Tools/run-headless-tests.sh
# Godot 4 ヘッドレス自動検証スクリプト（タイムアウト付き・再実行可能）
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GAME_DIR="${PROJECT_ROOT}/Game"

GODOT_BIN="${GODOT_BIN:-${HOME}/.local/opt/godot/godot}"
IMPORT_TIMEOUT_SEC="${IMPORT_TIMEOUT_SEC:-60}"
RUN_TIMEOUT_SEC="${RUN_TIMEOUT_SEC:-240}"

if [ ! -x "${GODOT_BIN}" ]; then
  echo "[ERROR] Godot binary not found or not executable: ${GODOT_BIN}" >&2
  echo "        Set GODOT_BIN=/path/to/godot or install to \$HOME/.local/opt/godot/godot" >&2
  exit 1
fi

if [ ! -f "${GAME_DIR}/project.godot" ]; then
  echo "[ERROR] project.godot not found in ${GAME_DIR}" >&2
  exit 1
fi

echo "============================================================"
echo " driving-game Godot Headless Test Runner"
echo " Godot  : $("${GODOT_BIN}" --version)"
echo " Project: ${GAME_DIR}"
echo "============================================================"

TMP_LOG_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_LOG_DIR}"' EXIT

check_log_for_errors() {
  local log_file="$1"
  local step_name="$2"
  if grep -E "(SCRIPT ERROR:|Parse Error:|Failed to load script|ERROR: Cannot load)" "${log_file}" >/dev/null 2>&1; then
    echo "[FAIL] ${step_name}: Runtime or parse error detected in output:" >&2
    grep -nE "(SCRIPT ERROR:|Parse Error:|Failed to load script|ERROR: Cannot load)" "${log_file}" >&2
    return 1
  fi
  return 0
}

echo ""
echo "[Step 1/4] Headless editor resource import (timeout: ${IMPORT_TIMEOUT_SEC}s)"
timeout "${IMPORT_TIMEOUT_SEC}" "${GODOT_BIN}" --headless --path "${GAME_DIR}" --editor --quit >"${TMP_LOG_DIR}/step1_import.log" 2>&1
check_log_for_errors "${TMP_LOG_DIR}/step1_import.log" "Step 1 (Import)"
echo "[PASS] Resource import completed"

echo ""
echo "[Step 2/4] GDScript syntax / parse check"
SCRIPT_COUNT=0
while IFS= read -r -d '' gd_file; do
  rel_path="res://${gd_file#${GAME_DIR}/}"
  SCRIPT_COUNT=$((SCRIPT_COUNT + 1))
  if ! timeout 15 "${GODOT_BIN}" --headless --path "${GAME_DIR}" --script "${rel_path}" --check-only >"${TMP_LOG_DIR}/check_${SCRIPT_COUNT}.log" 2>&1; then
    echo "[FAIL] Syntax check failed for ${rel_path}:" >&2
    cat "${TMP_LOG_DIR}/check_${SCRIPT_COUNT}.log" >&2
    exit 1
  fi
  check_log_for_errors "${TMP_LOG_DIR}/check_${SCRIPT_COUNT}.log" "Syntax check (${rel_path})"
done < <(find "${GAME_DIR}/scripts" "${GAME_DIR}/tests" -type f -name '*.gd' -print0 | sort -z)
echo "[PASS] All ${SCRIPT_COUNT} GDScript files passed parse check"

echo ""
echo "[Step 3/4] Main scene boot & short run check (30 frames, timeout: 30s)"
timeout 30 "${GODOT_BIN}" --headless --path "${GAME_DIR}" --quit-after 30 >"${TMP_LOG_DIR}/step3_boot.log" 2>&1
check_log_for_errors "${TMP_LOG_DIR}/step3_boot.log" "Step 3 (Main scene boot)"
echo "[PASS] Main scene booted and exited cleanly"

echo ""
echo "[Step 4/4] Automated physics simulation & vehicle smoke test (timeout: ${RUN_TIMEOUT_SEC}s)"
STEP4_EXIT=0
timeout "${RUN_TIMEOUT_SEC}" "${GODOT_BIN}" --headless --path "${GAME_DIR}" --script res://tests/headless_smoke_test.gd >"${TMP_LOG_DIR}/step4_smoke.log" 2>&1 || STEP4_EXIT=$?
cat "${TMP_LOG_DIR}/step4_smoke.log"
if [ "${STEP4_EXIT}" -ne 0 ]; then
  echo "[FAIL] Step 4 exited with code ${STEP4_EXIT}" >&2
  exit "${STEP4_EXIT}"
fi
check_log_for_errors "${TMP_LOG_DIR}/step4_smoke.log" "Step 4 (Smoke test)"

echo ""
echo "============================================================"
echo " ALL HEADLESS TESTS PASSED"
echo "============================================================"
