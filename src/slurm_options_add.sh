#!/usr/bin/env bash
set -euo pipefail

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="odev"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$SCRIPT_DIR")"}"

# get hostname
url="${HOSTNAME}"
hostname="${url%%.*}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# constants
TMP_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths tmp)"
INVENTORY_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths inventory)"

# get input flag
#mode=$1

# create slurm.options file
> "$TMP_PATH/slurm.options"

# nodes
#if [ "$mode" == "default" ]; then
  nodes="1"
#elif [ "$mode" == "max" ]; then
#  nodes=$(printf '%s\n' "$my_servers" | awk 'NF {n++} END {print n+0}')
#fi

# ntasks
ntasks="1"

# ntasks-per-node
ntasks-per-node="1"

# get reserved servers
my_servers=$(python3 "$ODEV_PATH/booking/client.py" --odev-path "$ODEV_PATH" --booked-hosts) || exit 1

# loop through reserved servers
cpus_per_task=()
for server in $my_servers; do
  if [[ "$server" == "$local_server" ]]; then
    cmdb_file="/opt/$server.yml"
  else
    cmdb_file="/opt/cmdb/$server.yml"
  fi

  # cpus-per-task
  cpu_count=$(python3 "$ODEV_PATH/src/cmdb_get.py" --db "$cmdb_file" cpu count) || exit 1

  # add to array
  cpus_per_task+=("$cpu_count")
done

# get maximum values
cpus_per_task=$(printf '%s\n' "${cpus_per_task[@]}" | sort -nr | head -n 1)

# add to slurm.options
printf '%s\n' "nodes=$nodes" >> "$TMP_PATH/slurm.options"
printf '%s\n' "ntasks=$ntasks" >> "$TMP_PATH/slurm.options"
printf '%s\n' "ntasks-per-node=$ntasks-per-node" >> "$TMP_PATH/slurm.options"
printf '%s\n' "cpus-per-task=$cpus_per_task" >> "$TMP_PATH/slurm.options"

# author: https://github.com/jmoya82