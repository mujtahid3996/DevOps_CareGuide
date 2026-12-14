#!/usr/bin/env bash
# System health check. Exit codes: 0 healthy, 1 warning, 2 critical.
set -euo pipefail

CPU_T=90
MEM_T=85
DISK_T=80
CRIT_MARGIN=10
JSON=0
LOG_FILE="${LOG_FILE:-health_log.txt}"
MAX_BYTES="${MAX_BYTES:-1048576}"
KEEP=5

usage() {
  cat <<EOF
Usage: ${0##*/} [--cpu N] [--mem N] [--disk N] [--json] [--help]

  --cpu N    CPU warning threshold in percent (default $CPU_T)
  --mem N    memory warning threshold in percent (default $MEM_T)
  --disk N   disk warning threshold in percent (default $DISK_T)
  --json     write the entry as one JSON line
  --help     show this help

A value ${CRIT_MARGIN} points above a threshold (max 98) is critical.
Environment: LOG_FILE, MAX_BYTES
Exit codes: 0 healthy, 1 warning, 2 critical or script error
EOF
}

die() { echo "Error: $*" >&2; exit 2; }
trap 'echo "Error: check failed at line $LINENO" >&2; exit 2' ERR

need_number() {
  if ! [[ "${2:-}" =~ ^[0-9]{1,3}$ ]] || ((10#$2 < 1 || 10#$2 > 100)); then
    die "$1 needs a number from 1 to 100"
  fi
}

while (($#)); do
  case "$1" in
    --cpu)  need_number "$1" "${2:-}"; CPU_T=$((10#$2)); shift 2 ;;
    --mem)  need_number "$1" "${2:-}"; MEM_T=$((10#$2)); shift 2 ;;
    --disk) need_number "$1" "${2:-}"; DISK_T=$((10#$2)); shift 2 ;;
    --json) JSON=1; shift ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

STATUS=0
WARNINGS=()

check() { # name value threshold
  local crit=$(($3 + CRIT_MARGIN))
  ((crit > 98)) && crit=98
  if (($2 > $3)); then
    WARNINGS+=("$1 is ${2}% (threshold ${3}%)")
    if (($2 >= crit)); then STATUS=2; elif ((STATUS < 1)); then STATUS=1; fi
  fi
}

cpu_usage() {
  local u1 n1 s1 i1 w1 q1 sq1 st1 u2 n2 s2 i2 w2 q2 sq2 st2
  read -r _ u1 n1 s1 i1 w1 q1 sq1 st1 _ </proc/stat
  sleep 1
  read -r _ u2 n2 s2 i2 w2 q2 sq2 st2 _ </proc/stat
  local idle=$((i2 + w2 - i1 - w1))
  local total=$((u2 + n2 + s2 + i2 + w2 + q2 + sq2 + st2 - u1 - n1 - s1 - i1 - w1 - q1 - sq1 - st1))
  ((total > 0)) || { echo 0; return; }
  echo $((100 * (total - idle) / total))
}

json_escape() {
  local s=${1//\\/\\\\}
  printf '%s' "${s//\"/\\\"}"
}

CPU=$(cpu_usage)
MEM=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{printf "%d", (t-a)*100/t}' /proc/meminfo)
read -r L1 L5 L15 _ </proc/loadavg

check CPU "$CPU" "$CPU_T"
check Memory "$MEM" "$MEM_T"

# "percent mountpoint" for every real filesystem
DF_OUT=$(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null || df -P)
DISKS=$(awk 'NR>1 && $5 ~ /%$/ {p=$5; sub(/%/,"",p); m=$6; for(i=7;i<=NF;i++) m=m " " $i; print p, m}' <<<"$DF_OUT")
while read -r pct mount; do
  [[ -n "$pct" ]] && check "Disk $mount" "$pct" "$DISK_T"
done <<<"$DISKS"

# pid, memory percent, command name
TOP=$(ps -eo pid=,pmem=,comm= --sort=-pmem | awk 'NR<=5')
TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)

render_json() {
  local sep="" pct mount pid pmem comm w
  printf '{"timestamp":"%s","status":%d,"cpu_percent":%d,"memory_percent":%d,' "$TS" "$STATUS" "$CPU" "$MEM"
  printf '"load_average":[%s,%s,%s],"disks":[' "$L1" "$L5" "$L15"
  while read -r pct mount; do
    [[ -n "$pct" ]] || continue
    printf '%s{"mount":"%s","used_percent":%d}' "$sep" "$(json_escape "$mount")" "$pct"
    sep=,
  done <<<"$DISKS"
  printf '],"top_processes":['
  sep=""
  while read -r pid pmem comm; do
    printf '%s{"pid":%d,"mem_percent":%s,"command":"%s"}' "$sep" "$pid" "$pmem" "$(json_escape "$comm")"
    sep=,
  done <<<"$TOP"
  printf '],"warnings":['
  sep=""
  for w in "${WARNINGS[@]+"${WARNINGS[@]}"}"; do
    printf '%s"%s"' "$sep" "$(json_escape "$w")"
    sep=,
  done
  printf ']}\n'
}

render_text() {
  echo "=== $TS status=$STATUS ==="
  echo "CPU: ${CPU}%  Memory: ${MEM}%  Load: $L1 $L5 $L15"
  echo "Disks (used% mount):"
  echo "$DISKS"
  echo "Top 5 processes by memory (pid mem% command):"
  echo "$TOP"
}

rotate_log() {
  [[ -f "$LOG_FILE" ]] || return 0
  (($(wc -c <"$LOG_FILE") >= MAX_BYTES)) || return 0
  local i
  for ((i = KEEP - 1; i >= 1; i--)); do
    if [[ -f "$LOG_FILE.$i" ]]; then mv -f "$LOG_FILE.$i" "$LOG_FILE.$((i + 1))"; fi
  done
  mv -f "$LOG_FILE" "$LOG_FILE.1"
}

rotate_log
if ((JSON)); then render_json >>"$LOG_FILE"; else render_text >>"$LOG_FILE"; fi

for w in "${WARNINGS[@]+"${WARNINGS[@]}"}"; do
  echo "[WARNING] $w"
done
exit "$STATUS"
