#!/bin/bash

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# resolve data folder
odev_path="$(python3 "$SCRIPT_DIR/odev_path.py")" || exit 1
folder="${1:-$odev_path}"
access="${2:-write}"

# check on existing folder
if [[ ! -d "$odev_path" ]]; then
  python3 "$SCRIPT_DIR/odev_messages.py" --error directory_not_found -- "$odev_path"
  exit 1
fi

# allow missing child folders when creating data
if [[ "$access" == "write" ]]; then
  while [[ ! -e "$folder" && ! -L "$folder" ]]; do
    folder="$(dirname "$folder")"
  done
fi

if [[ ! -d "$folder" ]]; then
  python3 "$SCRIPT_DIR/odev_messages.py" --error directory_not_found -- "$folder"
  exit 1
fi
if [[ ! -r "$folder" || ! -x "$folder" || ( "$access" == "write" && ! -w "$folder" ) ]]; then
  python3 "$SCRIPT_DIR/odev_messages.py" --error permission_denied -- "$folder"
  exit 1
fi
