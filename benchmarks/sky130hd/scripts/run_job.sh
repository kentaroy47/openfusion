#!/usr/bin/env bash
# =============================================================================
# run_job.sh — Portable local runner (zero cluster/scheduler dependencies)
#   Usage: run_job.sh <job_name> <threads> <log_file> <script_path> [args...]
# =============================================================================
set -euo pipefail
JOBNAME="${1:?usage: run_job.sh <jobname> <threads> <log_file> <script_path> [args...]}"
THREADS="${2:?}"
LOGFILE="${3:?}"
SCRIPT="${4:?}"
shift 4

mkdir -p "$(dirname "$LOGFILE")"
export THREADS
echo "[$JOBNAME] host=$(hostname) threads=$THREADS date=$(date -Is)" > "$LOGFILE"
exec /bin/bash "$SCRIPT" "$@" >> "$LOGFILE" 2> "${LOGFILE}.err"
