#!/bin/bash

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="$(basename "$(dirname "$(dirname "$SCRIPT_DIR")")")"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$(dirname "$SCRIPT_DIR")")"}"

# Help is available without a Tailscale login.
mode=--participant
for arg in "$@"; do
  [[ "$arg" == --help || "$arg" == -h ]] && mode=--help-only
done
"$ODEV_PATH/src/booking_available.sh" "$ODEV_PATH" "$mode" || exit $?

# set KEY
KEY="$(printf '%s_%s' "$COMMAND" "$SUBCOMMAND" | tr '[:lower:]' '[:upper:]')"

# read command description, command flags, mandatory flags
command_description="$("$ODEV_PATH/src/cmd_description_read.sh" "$ODEV_PATH" "$KEY")"
mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")
mandatory_flags="$("$ODEV_PATH/src/cmd_mandatory_flags_read.sh" "$ODEV_PATH" "$KEY")"

# (maybe) print help
print_range="0"
print_default="0"
print_both="0"
"$ODEV_PATH/src/cmd_help_print.sh" --maybe \
  "$CLI_NAME" "$COMMAND" "$SUBCOMMAND" "$command_description" \
  "$print_range" "$print_default" "$print_both" \
  "${flags[@]}" -- "$@" && exit 0 || true

# parse flags
parsed_flags="$("$ODEV_PATH/src/cmd_parse.sh" --params "${flags[@]}" -- "$@")" || exit 1

# read flags
if [[ -n "$parsed_flags" ]]; then
  declare -A V
  while IFS='=' read -r k v; do
    V["$k"]="$v"
  done <<< "$parsed_flags"
fi

# assign flags
history=${V[history]:--}

# list reservations
list_args=(--list)
if [[ "$history" != "-" ]]; then
  if [[ "$history" != today && "$history" != yesterday && "$history" != tomorrow ]] &&
     { [[ ! "$history" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
       ! booking_day=$(date -d "$history" +%F 2>/dev/null) || [[ "$booking_day" != "$history" ]]; }; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_booking_date -- "$history"
    exit 1
  fi
  list_args+=(--date "$history")
fi
exec python3 "$ODEV_PATH/booking/client.py" --odev-path "$ODEV_PATH" "${list_args[@]}"
