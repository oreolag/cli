#!/usr/bin/env bash

set -euo pipefail

# The project and application must be accessible on the selected worker.
# Slurm resource options are passed to sbatch before this script starts.
# Arguments: <config> <application> [application arguments...]

# format
bold=$(tput bold 2>/dev/null || true)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0 2>/dev/null || true)

# constants
PROJECT_PATH="${SLURM_SUBMIT_DIR:?Submit this script using sbatch}"

# inputs
config="${1:?Configuration file required}"
shift
: "${1:?Application command required}"

# change directory
cd "$PROJECT_PATH" || exit 1

echo "${bold}Slurm job:${normal}"
printf 'Job ID:   %s\n' "$SLURM_JOB_ID"
printf 'Worker:   %s\n' "$(hostname)"
printf 'Started:  %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
#echo "Working directory: $PWD"
echo ""

# print configuration file
echo "${bold}Configuration file:${normal}"
cat "$PROJECT_PATH/$config"
echo ""

srun \
  --cpus-per-task="${SLURM_CPUS_PER_TASK:-1}" \
  --chdir="$PROJECT_PATH" \
  "$@"
