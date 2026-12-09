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
gh_status="0"
tailscale_status="0"
for flag in "$@"; do
  case "$flag" in
    --gh|-g) gh_status="1" ;;
    --tailscale|-t) tailscale_status="1" ;;
    *)
      python3 "$ODEV_PATH/src/odev_messages.py" --error unknown_flag -- "$flag"
      exit 1
      ;;
  esac
done

# check on flags
if [[ "$gh_status" == "1" && "$tailscale_status" == "1" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error conflicting_flags -- --gh --tailscale
  exit 1
fi
if [[ "$gh_status" == "0" && "$tailscale_status" == "0" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_required_flag -- "--gh or --tailscale"
  exit 1
fi

# check on tools
if [[ "$gh_status" == "1" ]]; then
  tool="gh"
else
  tool="tailscale"
fi
if ! command -v "$tool" >/dev/null 2>&1; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_tool -- "$tool"
  exit 1
fi

# print GitHub authentication status
if [[ "$gh_status" == "1" ]]; then
  gh auth status
  exit $?
fi

# print Tailscale connection status
tailscale status || exit $?

# print tailscale information
tailnet_info="$(tailscale status --json 2>/dev/null | python3 -c '
import json
import sys

try:
    status = json.load(sys.stdin)
    address = next(ip for ip in status.get("TailscaleIPs", []) if ":" not in ip)
    name = (status.get("CurrentTailnet") or {}).get("MagicDNSSuffix", "")
    if status.get("BackendState") == "Running" and name:
        print(address, name.rstrip("."))
except (ValueError, AttributeError, StopIteration):
    pass
' 2>/dev/null)" || tailnet_info=""
if [[ -n "$tailnet_info" ]]; then
    read -r tailnet_ip tailnet_name <<< "$tailnet_info"
    tailnet_interface="$(ip -4 -o addr show | awk -v address="$tailnet_ip" '
        { split($4, ip, "/"); if (ip[1] == address) { sub(/@.*/, "", $2); print $2 } }
    ')"
    echo "Tailnet interface  : ${bold}${tailnet_interface:-n/a}${normal}"
    echo "Tailnet IP         : ${bold}$tailnet_ip${normal}"
    echo "Tailnet name       : ${bold}$tailnet_name${normal}"
fi

# author: https://github.com/jmoya82
