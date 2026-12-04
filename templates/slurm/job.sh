#!/usr/bin/env bash
#SBATCH --job-name=matrix
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --mem=1G
#SBATCH --time=00:05:00
#SBATCH --output=matrix-%j.out
#SBATCH --error=matrix-%j.err

set -euo pipefail

# Copy this script into the Python project and submit from that directory.
# The project must be available at the same path on the execution server.
cd "${SLURM_SUBMIT_DIR:?Submit this script using sbatch}"
config="${1:-config_001.json}"

# Core affinity and local memory placement require configured Slurm task plugins.
# These settings do not guarantee that the task fits within one NUMA region.
srun --cpu-bind=cores --mem-bind=local python3 matrix.py --config "$config"
