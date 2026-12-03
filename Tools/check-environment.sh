#!/usr/bin/env bash
# ==============================================================================
# Tools/check-environment.sh
# 開発サーバー環境チェック用（読み取り専用・機密情報非出力）
# ==============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Node.js / Codex CLI がデフォルト PATH 外にある場合の一時参照用
LOCAL_NODE_BIN="${HOME}/.local/node/bin"
NODE_IN_DEFAULT_PATH="no"
if command -v node >/dev/null 2>&1; then
  NODE_IN_DEFAULT_PATH="yes"
fi
if [ -d "${LOCAL_NODE_BIN}" ]; then
  export PATH="${LOCAL_NODE_BIN}:${PATH}"
fi

section() {
  printf "\n=== %s ===\n" "$1"
}

check_cmd() {
  local label="$1"
  local cmd="$2"
  shift 2
  if command -v "${cmd}" >/dev/null 2>&1; then
    local ver
    ver="$("$@" 2>&1 | head -n 1)"
    printf "  %-14s: OK (%s)\n" "${label}" "${ver}"
  else
    printf "  %-14s: NOT FOUND\n" "${label}"
  fi
}

echo "============================================================"
echo " driving-game Development Environment Check (Read-Only)"
echo " Date: $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "============================================================"

section "1. OS & Kernel"
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  printf "  OS            : %s\n" "${PRETTY_NAME:-unknown}"
else
  printf "  OS            : unknown\n"
fi
printf "  Kernel        : %s\n" "$(uname -srmo)"

section "2. CPU"
if command -v lscpu >/dev/null 2>&1; then
  CPU_MODEL="$(LC_ALL=C lscpu | awk -F: '/Model name:/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
  CPU_CORES="$(LC_ALL=C lscpu | awk -F: '/^CPU\(s\):/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
  printf "  Model         : %s\n" "${CPU_MODEL:-unknown}"
  printf "  Logical CPUs  : %s\n" "${CPU_CORES:-unknown}"
else
  printf "  CPU           : lscpu not available\n"
fi

section "3. Memory"
free -h | awk '
  /^Mem:/  { printf "  RAM           : total=%s, used=%s, available=%s\n", $2, $3, $7 }
  /^Swap:/ { printf "  Swap          : total=%s, used=%s, free=%s\n", $2, $3, $4 }
'

section "4. Disk"
df -h "${PROJECT_DIR}" | awk 'NR==2 { printf "  Mount %-6s  : size=%s, used=%s, avail=%s (%s used)\n", $6, $2, $3, $4, $5 }'

section "5. Git & Git LFS"
check_cmd "git" git git --version
check_cmd "git-lfs" git-lfs git lfs version

section "6. Node.js & npm"
check_cmd "node" node node -v
check_cmd "npm" npm npm -v
printf "  Default PATH  : %s (fallback checked: %s)\n" "${NODE_IN_DEFAULT_PATH}" "${LOCAL_NODE_BIN}"

section "7. Python"
check_cmd "python3" python3 python3 --version
if python3 -m venv --help >/dev/null 2>&1; then
  printf "  %-14s: OK\n" "python3-venv"
else
  printf "  %-14s: NOT FOUND\n" "python3-venv"
fi

section "8. Codex CLI & Utilities"
check_cmd "codex" codex codex --version
check_cmd "tmux" tmux tmux -V
check_cmd "unzip" unzip unzip -v
check_cmd "zip" zip bash -c 'zip -v | sed -n "2p"'
check_cmd "tree" tree tree --version

section "9. Tailscale Status (No Personal Info)"
if command -v tailscale >/dev/null 2>&1; then
  TS_SVC="$(systemctl is-active tailscaled 2>/dev/null || echo 'unknown')"
  printf "  tailscaled    : %s\n" "${TS_SVC}"
  if command -v jq >/dev/null 2>&1; then
    TS_SUMMARY="$(tailscale status --json 2>/dev/null | jq -r '"backend=\(.BackendState // "unknown"), online=\(.Self.Online // false), host=\(.Self.HostName // "unknown")"' 2>/dev/null || echo 'unavailable')"
    printf "  Node Status   : %s\n" "${TS_SUMMARY}"
  else
    printf "  Node Status   : (jq not found; skipped JSON parse)\n"
  fi
else
  printf "  tailscale     : NOT FOUND\n"
fi

section "10. Git Repository Status"
if git -C "${PROJECT_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  BRANCH="$(git -C "${PROJECT_DIR}" symbolic-ref --short HEAD 2>/dev/null || git -C "${PROJECT_DIR}" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  COMMIT_COUNT="$(git -C "${PROJECT_DIR}" rev-list --count HEAD 2>/dev/null || echo '0')"
  DIRTY_COUNT="$(git -C "${PROJECT_DIR}" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
  LFS_LOCAL="$(git -C "${PROJECT_DIR}" config --local --get filter.lfs.process >/dev/null 2>&1 && echo 'enabled (local)' || echo 'not configured locally')"
  GIT_NAME_SET="$(git -C "${PROJECT_DIR}" config --get user.name >/dev/null 2>&1 && echo 'set' || echo 'NOT SET')"
  GIT_EMAIL_SET="$(git -C "${PROJECT_DIR}" config --get user.email >/dev/null 2>&1 && echo 'set' || echo 'NOT SET')"
  printf "  Project Dir   : %s\n" "${PROJECT_DIR}"
  printf "  Branch        : %s\n" "${BRANCH}"
  printf "  Commits       : %s\n" "${COMMIT_COUNT}"
  printf "  Uncommitted   : %s file(s)\n" "${DIRTY_COUNT}"
  printf "  Git LFS       : %s\n" "${LFS_LOCAL}"
  printf "  Git Identity  : user.name=%s, user.email=%s\n" "${GIT_NAME_SET}" "${GIT_EMAIL_SET}"
else
  printf "  Repository    : NOT A GIT REPOSITORY\n"
fi

section "11. Game Engines & Related SDKs"
if command -v unity-editor >/dev/null 2>&1 || command -v Unity >/dev/null 2>&1; then
  printf "  Unity         : INSTALLED\n"
else
  printf "  Unity         : Not installed (expected at current phase)\n"
fi
if command -v godot >/dev/null 2>&1 || command -v godot4 >/dev/null 2>&1; then
  printf "  Godot         : INSTALLED\n"
else
  printf "  Godot         : Not installed (expected at current phase)\n"
fi
if command -v dotnet >/dev/null 2>&1; then
  printf "  .NET SDK      : OK (%s)\n" "$(dotnet --version 2>&1 | head -n 1)"
else
  printf "  .NET SDK      : Not installed (optional until engine selection)\n"
fi

echo ""
echo "Check completed (read-only)."
