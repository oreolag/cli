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
url="${HOSTNAME:-$(hostname -s)}"
hostname="${url%%.*}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# constants
CMDB_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths cmdb)"
INVENTORY_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths inventory)"
SLURM_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths slurm)"
TMP_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths tmp)"

# inputs
OUTPUT_PATH="${1:-"$TMP_PATH"}"

# get reserved servers
my_servers="$hostname"
my_servers+=" $(python3 "$ODEV_PATH/booking/client.py" --odev-path "$ODEV_PATH" --booked-hosts)" || exit 1

# partition
partition_name=$(awk '
  /^[[:space:]]*#/ { next }
  /(^|[[:space:]])Default=YES([[:space:]]|$)/ {
    for (i = 1; i <= NF; i++)
      if ($i ~ /^PartitionName=/) {
        sub(/^PartitionName=/, "", $i)
        print $i
        exit
      }
  }
' "${SLURM_PATH}/slurm.conf")

# nodelist
#nodelist=$(printf '%s\n' $my_servers | paste -sd ',' -)
nodelist="$hostname"

# nodes
nodes=$(printf '%s\n' "$nodelist" | awk -F',' '{print NF}')

# time
time=$(awk '
  /^[[:space:]]*#/ { next }
  /(^|[[:space:]])Default=YES([[:space:]]|$)/ {
    for (i = 1; i <= NF; i++)
      if ($i ~ /^MaxTime=/) {
        sub(/^MaxTime=/, "", $i)
        print $i
        exit
      }
  }
' "${SLURM_PATH}/slurm.conf")

# memory per node (all configured RAM, in MiB)
memory=$(awk -v node="$hostname" '
  /^[[:space:]]*#/ { next }
  $1 == "NodeName=" node {
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^RealMemory=/) {
        sub(/^RealMemory=/, "", $i)
        print $i
        exit
      }
    }
  }
' "${SLURM_PATH}/slurm.conf")
if [[ ! "$memory" =~ ^[1-9][0-9]*$ ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- \
    "RealMemory for $hostname" "$memory" "positive integer in MiB"
  exit 1
fi

# temporary disk per node (configured capacity, in MiB)
tmp_disk=$(awk -v node="$hostname" '
  /^[[:space:]]*#/ { next }
  $1 == "NodeName=" node {
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^TmpDisk=/) {
        sub(/^TmpDisk=/, "", $i)
        print $i
        exit
      }
    }
  }
' "${SLURM_PATH}/slurm.conf")
if [[ -n "$tmp_disk" && ! "$tmp_disk" =~ ^(0|[1-9][0-9]*)$ ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- \
    "TmpDisk for $hostname" "$tmp_disk" "nonnegative integer in MiB"
  exit 1
fi

# ntasks
ntasks="1"

# ntasks-per-node
ntasks_per_node="1"

# loop through reserved servers
cpus_per_task=()
for server in $my_servers; do
  server="${server%%.*}"
  if [[ "$server" == "$hostname" ]]; then
    cmdb_file="$CMDB_PATH/$server.yml"
  else
    cmdb_file="$CMDB_PATH/cmdb/$server.yml"
  fi

  # cpus-per-task
  cpu_count=$(python3 "$ODEV_PATH/src/cmdb_get.py" --db "$cmdb_file" cpu count) || exit 1
  cpus_per_task+=("$cpu_count")

  # more

done

#cpus=$(awk -v hostname="$hostname" '
#  /^[[:space:]]*#/ { next }
#  {
#    node = ""
#    cpu_count = ""
#    for (i = 1; i <= NF; i++) {
#      if ($i ~ /^NodeName=/)
#        node = substr($i, 10)
#      if ($i ~ /^CPUs=/)
#        cpu_count = substr($i, 6)
#    }
#    if (node == hostname) {
#      print cpu_count
#      exit
#    }
#  }
#' "${SLURM_PATH}/slurm.conf")

# get maximum values
cpus_per_task=$(printf '%s\n' "${cpus_per_task[@]}" | sort -nr | head -n 1)

# create slurm.options after all CMDB values have been read
mkdir -p "$OUTPUT_PATH"
> "$OUTPUT_PATH/slurm.options"

# add to slurm.options
printf '%s\n' "--partition=$partition_name" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--nodelist=$nodelist" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--nodes=$nodes" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--time=$time" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--ntasks=$ntasks" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--ntasks-per-node=$ntasks_per_node" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--cpus-per-task=$cpus_per_task" >> "$OUTPUT_PATH/slurm.options"
printf '%s\n' "--mem=$memory" >> "$OUTPUT_PATH/slurm.options"
if [[ -n "$tmp_disk" && "$tmp_disk" != "0" ]]; then
  printf '%s\n' "--tmp=$tmp_disk" >> "$OUTPUT_PATH/slurm.options"
fi

# author: https://github.com/jmoya82
