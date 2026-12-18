#!/usr/bin/env bash
set -euo pipefail

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="odev"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$SCRIPT_DIR")"}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# constants
SLURM_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths slurm)"
TMP_PATH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths tmp)"

# inputs
OUTPUT_PATH="${1:-"$TMP_PATH"}"
username="$(id -un)"
OUTPUT_FILE="$OUTPUT_PATH/slurm.options_$username"

# get reserved servers, including the current host when booked
my_servers=$(ODEV_BOOKING_OUTPUT_TERM=dumb python3 "$ODEV_PATH/booking/client.py" \
  --odev-path "$ODEV_PATH" --list --active | awk -F ' : ' '
  /^\| / && NF == 7 {
    server = $2
    sub(/[[:space:]]+$/, "", server)
    sub(/\..*$/, "", server)
    if (server != "Server" && server != "") print server
  }
' | LC_ALL=C sort -u) || exit 1

if [[ -z "$my_servers" && -z "${1:-}" ]]; then
  mkdir -p "$OUTPUT_PATH"
  > "$OUTPUT_FILE"
  exit 0
fi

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

# nodes
nodes="1"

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

# ntasks
ntasks="1"

# ntasks-per-node
ntasks_per_node="1"

# loop through reserved servers configured as Slurm workers
nodelist=""
cpus_per_task=""
memory=""
tmp_disk=""
for server in $my_servers; do
  resources=$(awk -v node="$server" '
    $1 == "NodeName=" node {
      cpus = memory = disk = ""
      for (i = 2; i <= NF && $i !~ /^#/; i++) {
        if ($i ~ /^CPUs=./) cpus = substr($i, 6)
        if ($i ~ /^RealMemory=./) memory = substr($i, 12)
        if ($i ~ /^TmpDisk=./) disk = substr($i, 9)
      }
      print cpus "|" memory "|" disk
      exit
    }
  ' "${SLURM_PATH}/slurm.conf") || exit 1
  [[ -n "$resources" ]] || continue
  IFS='|' read -r cpu_count node_memory node_disk <<< "$resources"

  # use the minimum per-node resources, leaving missing values empty
  if [[ -z "$nodelist" || -z "$cpu_count" ]] || {
    [[ -n "$cpus_per_task" ]] && (( cpu_count < cpus_per_task ))
  }; then
    cpus_per_task="$cpu_count"
  fi
  if [[ -z "$nodelist" || -z "$node_memory" ]] || {
    [[ -n "$memory" ]] && (( node_memory < memory ))
  }; then
    memory="$node_memory"
  fi
  if [[ -z "$nodelist" || -z "$node_disk" ]] || {
    [[ -n "$tmp_disk" ]] && (( node_disk < tmp_disk ))
  }; then
    tmp_disk="$node_disk"
  fi
  nodelist="${nodelist:+$nodelist,}$server"
done

if [[ -z "$nodelist" ]]; then
  printf '%s\n' 'No active bookings for configured Slurm workers.' >&2
  exit 1
fi

# create slurm.options after all worker values have been read
mkdir -p "$OUTPUT_PATH"
> "$OUTPUT_FILE"

# add to slurm.options
printf '%s\n' "--partition=$partition_name" >> "$OUTPUT_FILE"
printf '%s\n' "--nodelist=$nodelist" >> "$OUTPUT_FILE"
printf '%s\n' "--nodes=$nodes" >> "$OUTPUT_FILE"
printf '%s\n' "--time=$time" >> "$OUTPUT_FILE"
printf '%s\n' "--ntasks=$ntasks" >> "$OUTPUT_FILE"
printf '%s\n' "--ntasks-per-node=$ntasks_per_node" >> "$OUTPUT_FILE"
printf '%s\n' "--cpus-per-task=$cpus_per_task" >> "$OUTPUT_FILE"
printf '%s\n' "--mem=$memory" >> "$OUTPUT_FILE"
printf '%s\n' "--tmp=$tmp_disk" >> "$OUTPUT_FILE"

# author: https://github.com/jmoya82
