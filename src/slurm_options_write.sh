#!/usr/bin/env bash
set -euo pipefail

# usage: slurm_options_write.sh <project_path> <config> <job_id>

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# derive from SCRIPT_DIR
ODEV_PATH="${ODEV_PATH:-$(dirname "$SCRIPT_DIR")}"

# inputs
PROJECT_PATH="${1:-}"
config="${2:-}"
job_id="${3:-}"

if [[ -z "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "project path"
  exit 1
fi
if [[ -z "$config" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "configuration file"
  exit 1
fi
if [[ -z "$job_id" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "Slurm job ID"
  exit 1
fi
if [[ ! "$job_id" =~ ^[0-9]+$ ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- "Slurm job ID" "$job_id" "numeric job ID"
  exit 1
fi

# check on project
if [[ ! -d "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error project_not_found -- "$PROJECT_PATH"
  exit 1
fi

# derived
options_file="$PROJECT_PATH/slurm.options"
logs_path="$PROJECT_PATH/logs"
log_prefix="main.$(basename "$config" .json)"

# check on options file
if [[ ! -f "$options_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error file_not_found -- "$options_file"
  exit 1
fi
if [[ ! -r "$options_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error permission_denied -- "$options_file"
  exit 1
fi

# capture options when called, after the workflow has obtained the job ID
submission_options="$(cat "$options_file")" || exit 1

# save the options using odev's log directory and filename convention
mkdir -p "$logs_path" || exit 1
printf '%s\n' "$submission_options" > "$logs_path/$log_prefix-$job_id.opt" || exit 1
