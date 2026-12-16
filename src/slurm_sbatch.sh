#!/usr/bin/env bash
set -euo pipefail

# usage: slurm_sbatch.sh <project_path> <job_name> <config> <application> [arguments...]
# main.sbatch receives the config filename followed by the application arguments.
# Only the validated job ID is written to stdout.

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# derive from SCRIPT_DIR
ODEV_PATH="${ODEV_PATH:-$(dirname "$SCRIPT_DIR")}"

# inputs
PROJECT_PATH="${1:-}"
job_name="${2:-}"
config="${3:-}"

if [[ -z "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "project path"
  exit 1
fi
if [[ -z "$job_name" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "job name"
  exit 1
fi
if [[ -z "$config" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "configuration file"
  exit 1
fi
if [[ $# -lt 4 || -z "${4:-}" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "application command"
  exit 1
fi
shift 3

# check on project
if [[ ! -d "$PROJECT_PATH" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error project_not_found -- "$PROJECT_PATH"
  exit 1
fi
PROJECT_PATH="$(cd "$PROJECT_PATH" && pwd)" || exit 1

# derived
batch_file="$PROJECT_PATH/main.sbatch"
logs_path="$PROJECT_PATH/logs"
log_prefix="main.$(basename "$config" .json)"

# check on batch script
if [[ ! -f "$batch_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error file_not_found -- "$batch_file"
  exit 1
fi

# read the project's Slurm resource options (defines the array slurm_options)
source "$ODEV_PATH/src/slurm_options_read.sh" "$PROJECT_PATH/slurm.options" || exit 1

# prepare the submission directory and logs
cd "$PROJECT_PATH" || exit 1
mkdir -p "$logs_path" || exit 1

# submit without changing the application argument boundaries
submission_result="$(sbatch --parsable "${slurm_options[@]}" \
  --job-name="$job_name" \
  --chdir="$PROJECT_PATH" \
  --output="$logs_path/$log_prefix-%j.out" \
  --error="$logs_path/$log_prefix-%j.err" \
  --export=ALL \
  "$batch_file" "$config" "$@")" || exit 1

# --parsable can return job_id;cluster_name
job_id="${submission_result%%;*}"
if [[ ! "$job_id" =~ ^[0-9]+$ ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- "sbatch job ID" "$submission_result" "numeric job ID"
  exit 1
fi

# The workflow saves slurm.options and prints the submission message afterward.
printf '%s\n' "$job_id"
