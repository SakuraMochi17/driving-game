#!/usr/bin/env bash
# 引数なしは全回帰。B/C/D と通常ワールド統合も個別に実行できる。
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../Game" && pwd)"
godot_bin="${GODOT_BIN:-${HOME}/.local/opt/godot/godot}"
suite="${1:-all}"
case "$suite" in
  all|syntax|boot|smoke|b|c|d|e1|e2|p9b|p9c|pb|p9d|p9e|p9eui|p9efix|p9f) ;;
  *) echo "Usage: $0 [all|syntax|boot|smoke|b|c|d|e1|e2|p9b|p9c|pb|p9d|p9e|p9eui|p9efix|p9f]" >&2; exit 2 ;;
esac
if [[ ! -x "$godot_bin" ]]; then
  echo "Set GODOT_BIN to the Godot executable" >&2
  exit 1
fi

scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
export XDG_DATA_HOME="$scratch/data" XDG_CONFIG_HOME="$scratch/config" XDG_CACHE_HOME="$scratch/cache"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
echo "Godot $("$godot_bin" --version), suite=$suite"

run() {
  local label="$1" limit="$2" expected="$3"
  shift 3
  local log="$scratch/run.log"
  if ! timeout "$limit" "$godot_bin" --headless --path "$project_dir" "$@" >"$log" 2>&1; then
    cat "$log" >&2
    echo "[FAIL] $label" >&2
    return 1
  fi
  # headless editor は Unix ソケットが禁止された環境でも import を完了できる。
  # 呼出元まで一致する待受エラーだけを識別し、その他のエラーは必ず検出する。
  if ! awk -v importing="$label" '
    importing == "import" && /^ERROR: Condition "_sock == -1" is true. Returning: FAILED$/ {
      if (getline && /at: _inet_open \(drivers\/unix\/net_socket_unix.cpp:/) next
      bad = 1
    }
    importing == "import" && /^ERROR: Condition "err != OK" is true. Returning: ERR_CANT_CREATE$/ {
      if (getline && /at: listen \(core\/io\/tcp_server.cpp:/) next
      bad = 1
    }
    /SCRIPT ERROR:|Parse Error:|Failed to load|^\[FAIL\]|^ERROR:/ { bad = 1 }
    END { exit bad }
  ' "$log"; then
    cat "$log" >&2
    return 1
  fi
  if [[ -n "$expected" ]] && ! grep -Fq "$expected" "$log"; then
    cat "$log" >&2
    echo "[FAIL] Missing completion summary for $label" >&2
    return 1
  fi
  if [[ "$suite" == e2 && "$label" == *-E2 ]]; then cat "$log"; fi
  if [[ "$label" != syntax ]]; then echo "[PASS] $label $expected"; fi
}

selected() { [[ "$suite" == all || "$suite" == "$1" ]]; }

# 初回は project.godot が未生成の翻訳・フォントを先に参照する。
# キャッシュ生成後に改めて import ログを検査する。
if [[ ! -f "$project_dir/.godot/global_script_class_cache.cfg" ]]; then
  timeout "${IMPORT_TIMEOUT_SEC:-60}" "$godot_bin" --headless --path "$project_dir" --import >"$scratch/first-import.log" 2>&1 || { cat "$scratch/first-import.log" >&2; exit 1; }
fi
run import "${IMPORT_TIMEOUT_SEC:-60}" '' --import
if selected syntax; then
  count=0
  while IFS= read -r -d '' file; do
    run syntax 15 '' --script "res://${file#"$project_dir"/}" --check-only
    count=$((count + 1))
  done < <(find "$project_dir" -path "$project_dir/.godot" -prune -o -name '*.gd' -type f -print0 | sort -z)
  echo "[PASS] $count GDScript files"
fi
if selected boot; then
  run title 30 '' --quit-after 30
  run integrated-world 30 '' res://scenes/world/main_test_world.tscn --quit-after 30
  run legacy-world 30 '' res://scenes/world/main_test_world.tscn --quit-after 30 -- --legacy-physics
  run walk-world 30 '' res://scenes/world/player_walk_test_world.tscn --quit-after 30
fi
limit="${RUN_TIMEOUT_SEC:-480}"
if selected smoke; then
  # 実時間とゲーム時計の比を検査するため、このスイートだけは固定FPS早送りを使わない。
  run smoke "$limit" 'passed=125, failures=0' --script res://tests/headless_smoke_test.gd
fi
if selected b; then run B "$limit" 'PASS=100 FAIL=0' --fixed-fps 60 --script res://tests/phase8b_suspension_test.gd; fi
if selected c; then run C "$limit" 'PASS=76 FAIL=0' --fixed-fps 60 --script res://tests/phase8c_tire_dynamics_test.gd; fi
if selected d; then run D "$limit" 'PASS=40 FAIL=0' --fixed-fps 60 --script res://tests/phase8d_powertrain_test.gd; fi
if selected e1; then
  run integrated-E1 "$limit" 'PASS=19 FAIL=0' --fixed-fps 60 --script res://tests/phase8e1_world_test.gd
  run legacy-E1 "$limit" 'PASS=17 FAIL=0' --fixed-fps 60 --script res://tests/phase8e1_world_test.gd -- --legacy-physics
fi
if selected e2; then
  run integrated-E2 "$limit" 'E2 failures=0' --fixed-fps 60 --script res://tests/phase8e2_vehicle_test.gd
  run legacy-E2 "$limit" 'E2 failures=0' --fixed-fps 60 --script res://tests/phase8e2_vehicle_test.gd -- --legacy-physics
  run hold-E2 "$limit" 'E2 failures=0' --fixed-fps 60 --script res://tests/phase8e2_vehicle_test.gd -- --hold
fi
if selected p9b; then
  run player-9B "$limit" 'FAIL=0' --fixed-fps 60 --script res://tests/phase9b_player_test.gd
fi
if selected p9c; then
  run integrated-9C "$limit" 'FAIL=0' --fixed-fps 60 --script res://tests/phase9c_vehicle_entry_test.gd
  run legacy-9C "$limit" 'FAIL=0' --fixed-fps 60 --script res://tests/phase9c_vehicle_entry_test.gd -- --legacy-physics
fi
if selected pb; then
  run integrated-PB-input "$limit" 'PB input: PASS=43 FAIL=0' --fixed-fps 60 --script res://tests/phase9c_pb_input_test.gd
  run legacy-PB-input "$limit" 'PB input: PASS=43 FAIL=0' --fixed-fps 60 --script res://tests/phase9c_pb_input_test.gd -- --legacy-physics
fi
if selected p9d; then
  run integrated-9D "$limit" 'Phase 9-D facility: PASS=285 FAIL=0' --fixed-fps 60 --script res://tests/phase9d_facility_test.gd
  run legacy-9D "$limit" 'Phase 9-D facility: PASS=285 FAIL=0' --fixed-fps 60 --script res://tests/phase9d_facility_test.gd -- --legacy-physics
fi
if selected p9e; then
  run integrated-9E "$limit" 'Phase 9-E damage/traffic (integrated): PASS=104 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_damage_traffic_test.gd
  run legacy-9E "$limit" 'Phase 9-E damage/traffic (legacy): PASS=104 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_damage_traffic_test.gd -- --legacy-physics
fi

if selected p9eui; then
  run integrated-9E-UI "$limit" 'Phase 9-E UI feedback (integrated): PASS=193 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_ui_feedback_test.gd
  run legacy-9E-UI "$limit" 'Phase 9-E UI feedback (legacy): PASS=193 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_ui_feedback_test.gd -- --legacy-physics
fi

if selected p9f; then
  run integrated-9F "$limit" 'Phase 9-F life/economy: PASS=206 FAIL=0' --fixed-fps 60 --script res://tests/phase9f_life_economy_test.gd
  run legacy-9F "$limit" 'Phase 9-F life/economy: PASS=206 FAIL=0' --fixed-fps 60 --script res://tests/phase9f_life_economy_test.gd -- --legacy-physics
fi

if selected p9efix; then
  run integrated-9E-FIX "$limit" 'Phase 9-E recovery/render (integrated): PASS=52 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_recovery_render_test.gd
  run legacy-9E-FIX "$limit" 'Phase 9-E recovery/render (legacy): PASS=52 FAIL=0' --fixed-fps 60 --script res://tests/phase9e_recovery_render_test.gd -- --legacy-physics
fi
