#!/bin/bash

# example: odev get tailscale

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

# print tailscale information
installed="$("$ODEV_PATH/src/required_tools_print.sh" "$ODEV_PATH" "tailscale")"
if [[ "$installed" == "1" ]]; then
    logged_in="$("$ODEV_PATH/src/tailscale_auth_status.sh")"
    if [[ "$logged_in" == "1" ]]; then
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
    fi
fi

# author: https://github.com/jmoya82
