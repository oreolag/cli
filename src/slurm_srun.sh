#!/usr/bin/env bash
set -euo pipefail

# usage: slurm_srun.sh <project_path> <job_name> <application> [arguments...]

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# derive from SCRIPT_DIR
ODEV_PATH="${ODEV_PATH:-$(dirname "$SCRIPT_DIR")}"

# inputs
PROJECT_PATH="${1:-}"
job_name="${2:-}"

if [[ -z "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "project path"
  exit 1
fi
if [[ -z "$job_name" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "job name"
  exit 1
fi
if [[ $# -lt 3 || -z "${3:-}" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "application command"
  exit 1
fi
shift 2

# check on project
if [[ ! -d "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error project_not_found -- "$PROJECT_PATH"
  exit 1
fi

# read the project's Slurm resource options (defines the array slurm_options)
source "$ODEV_PATH/src/slurm_options_read.sh" "$PROJECT_PATH/slurm.options" || exit 1

# run the supplied application without changing its argument boundaries
exec srun "${slurm_options[@]}" \
  --job-name="$job_name" \
  --chdir="$PROJECT_PATH" \
  "$@"
