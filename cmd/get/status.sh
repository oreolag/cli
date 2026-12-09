#!/bin/bash

# example: odev get status --tailscale

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="odev"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$(dirname "$SCRIPT_DIR")")"}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# set KEY
KEY="$(printf '%s_%s' "$COMMAND" "$SUBCOMMAND" | tr '[:lower:]' '[:upper:]')"

# read command description, command flags, and mandatory flags
command_description="$("$ODEV_PATH/src/cmd_description_read.sh" "$ODEV_PATH" "$KEY")"
mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")
mandatory_flags="$("$ODEV_PATH/src/cmd_mandatory_flags_read.sh" "$ODEV_PATH" "$KEY")"

# (maybe) print help
print_range="0"
print_default="1"
print_both="0"
"$ODEV_PATH/src/cmd_help_print.sh" --maybe \
  "$CLI_NAME" "$COMMAND" "$SUBCOMMAND" "$command_description" \
  "$print_range" "$print_default" "$print_both" \
  "${flags[@]}" -- "$@" && exit 0 || true

# parse and assign flags
service=""
for flag in "$@"; do
  case "$flag" in
    --ansible|-a) selected="ansible" ;;
    --gh|-g) selected="gh" ;;
    --slurm|-s) selected="slurm" ;;
    --tailscale|-t) selected="tailscale" ;;
    *)
      python3 "$ODEV_PATH/src/odev_messages.py" --error unknown_flag -- "$flag"
      exit 1
      ;;
  esac

  # check on flags
  if [[ -n "$service" && "$service" != "$selected" ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error conflicting_flags -- "--$service" "--$selected"
    exit 1
  fi
  service="$selected"
done
if [[ -z "$service" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_required_flag -- "--ansible or --gh or --slurm or --tailscale"
  exit 1
fi

# check on tools
if [[ "$service" == "slurm" ]]; then
  tools=(scontrol sinfo squeue)
else
  tools=("$service")
fi
for tool in "${tools[@]}"; do
  installed="$("$ODEV_PATH/src/required_tools_print.sh" "$ODEV_PATH" "$tool")" || exit 1
  if [[ "$installed" == "0" ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error missing_tool -- "$tool"
    exit 1
  fi
done

# print Ansible version and configuration
if [[ "$service" == "ansible" ]]; then
  ansible --version
  exit $?
fi

# print GitHub authentication status
if [[ "$service" == "gh" ]]; then
  gh auth status
  exit $?
fi

# print Slurm controller, node and job status
if [[ "$service" == "slurm" ]]; then
  scontrol ping || exit $?
  sinfo -N -l || exit $?
  squeue
  exit $?
fi

# get Tailscale connection status
tailnet_json="$(tailscale status --json)" || exit $?
tailnet_info="$(python3 -c '
import json
import sys

status = json.load(sys.stdin)
state = status.get("BackendState", "Unknown")
print(state)
address = next((ip for ip in status.get("TailscaleIPs", []) if ":" not in ip), "")
name = (status.get("CurrentTailnet") or {}).get("MagicDNSSuffix", "")
if state == "Running" and address and name:
    print(address, name.rstrip("."))
' <<< "$tailnet_json")" || exit 1

# print tailscale information
IFS= read -r tailnet_status <<< "$tailnet_info"
echo "Tailnet status     : ${bold}$tailnet_status${normal}"
if [[ "$tailnet_info" == *$'\n'* ]]; then
    read -r tailnet_ip tailnet_name <<< "${tailnet_info#*$'\n'}"
    tailnet_interface="$(ip -4 -o addr show | awk -v address="$tailnet_ip" '
        { split($4, ip, "/"); if (ip[1] == address) { sub(/@.*/, "", $2); print $2 } }
    ')"
    echo "Tailnet interface  : ${bold}${tailnet_interface:-n/a}${normal}"
    echo "Tailnet IP         : ${bold}$tailnet_ip${normal}"
    echo "Tailnet name       : ${bold}$tailnet_name${normal}"
fi

# author: https://github.com/jmoya82
