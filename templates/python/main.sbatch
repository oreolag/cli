#!/usr/bin/env bash

set -euo pipefail

# The project and its .venv must be accessible on the selected worker.
# Slurm resource options are read from slurm.options by the workflow's
# run.sh and passed to sbatch before this script starts.
PROJECT_PATH="${SLURM_SUBMIT_DIR:?Submit this script using sbatch}"
config="${1:?Configuration file required}"

cd "$PROJECT_PATH" || exit 1

echo "Job: $SLURM_JOB_ID"
echo "Worker: $(hostname)"
echo "Working directory: $PWD"

srun \
  --cpus-per-task="${SLURM_CPUS_PER_TASK:-1}" \
  --chdir="$PROJECT_PATH" \
  "$PROJECT_PATH/.venv/bin/python" "$PROJECT_PATH/main.py" \
  --config "$PROJECT_PATH/$config"
