#!/usr/bin/env bash

set -euo pipefail

# The project and its .venv must be accessible on the selected worker.
# Slurm resource options are read from slurm.options by the workflow's
# run.sh and passed to sbatch before this script starts.

# format
bold=$(tput bold 2>/dev/null || true)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0 2>/dev/null || true)

# constants
PROJECT_PATH="${SLURM_SUBMIT_DIR:?Submit this script using sbatch}"

# inputs
config="${1:?Configuration file required}"

# change directory
cd "$PROJECT_PATH" || exit 1

echo "${bold}Slurm job:${normal}"
echo "Worker: $(hostname)"
echo "Batch job: $SLURM_JOB_ID"
echo "Date: $(date '+%Y-%m-%d %H:%M:%S %Z')"
#echo "Working directory: $PWD"
echo ""

# print configuration file
echo "${bold}Configuration file:${normal}"
cat "$PROJECT_PATH/$config"
echo ""

srun \
  --cpus-per-task="${SLURM_CPUS_PER_TASK:-1}" \
  --chdir="$PROJECT_PATH" \
  "$PROJECT_PATH/.venv/bin/python" "$PROJECT_PATH/main.py" \
  --config "$PROJECT_PATH/$config"
