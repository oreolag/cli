#!/usr/bin/env bash
#SBATCH --job-name=matrix
#SBATCH --partition=debug
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --time=00:02:00
#SBATCH --output=logs/slurm-%j.out
#SBATCH --error=logs/slurm-%j.err

set -euo pipefail

# The project and its .venv must be accessible on the selected worker.
# To select a worker explicitly: sbatch --nodelist=<worker> main.sbatch
cd "${SLURM_SUBMIT_DIR:?Submit this script using sbatch}"

echo "Job: $SLURM_JOB_ID"
echo "Worker: $(hostname)"
echo "Working directory: $PWD"

config="${1:-configs/config_001.json}"
srun --cpus-per-task="${SLURM_CPUS_PER_TASK:-1}" .venv/bin/python main.py --config "$config"
