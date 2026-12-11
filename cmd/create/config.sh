#!/usr/bin/env bash
set -euo pipefail

# example: odev create config --workflow python --project manual_project
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ODEV_PATH="${ODEV_PATH:-$(dirname "$(dirname "$SCRIPT_DIR")")}"
COMMAND="create"
SUBCOMMAND="config"
CLI_NAME="odev"
KEY="CREATE_CONFIG"

command_description="$("$ODEV_PATH/src/cmd_description_read.sh" "$ODEV_PATH" "$KEY")"
mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")
mandatory_flags="$("$ODEV_PATH/src/cmd_mandatory_flags_read.sh" "$ODEV_PATH" "$KEY")"

"$ODEV_PATH/src/cmd_help_print.sh" --maybe \
  "$CLI_NAME" "$COMMAND" "$SUBCOMMAND" "$command_description" \
  0 0 0 "${flags[@]}" -- "$@" && exit 0 || true

parsed_flags="$("$ODEV_PATH/src/cmd_parse.sh" --params "${flags[@]}" -- "$@")"
PROJECTS_PATH="$(python3 "$ODEV_PATH/src/odev_path.py" projects)"

# Validate supplied values before prompting, then each answer in turn.
declare -A V=()
for field in "" ${mandatory_flags//,/ }; do
  if [[ -n "$field" && "${V[$field]:--}" != "-" ]]; then
    continue
  fi
  parsed_flags="$("$ODEV_PATH/src/cmd_prompt.sh" --required "$mandatory_flags" \
    --field "$field" --params "${flags[@]}" -- "$parsed_flags")"
  if [[ -n "$parsed_flags" ]]; then
    while IFS='=' read -r key value; do
      V["$key"]="$value"
    done <<< "$parsed_flags"
  fi
  workflow=${V[workflow]:--}
  project=${V[project]:--}

  if [[ "$workflow" != "-" ]]; then
    if [[ ! "$workflow" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_workflow_name -- "$workflow"
      exit 1
    fi
    if [[ ! -d "$PROJECTS_PATH/$workflow" ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error workflow_not_found -- "$workflow"
      exit 1
    fi
  fi
  if [[ "$project" != "-" && ! "$project" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_project_name -- "$project"
    exit 1
  fi
  if [[ "$workflow" != "-" && "$project" != "-" ]]; then
    project_path="$PROJECTS_PATH/$workflow/$project"
    if [[ ! -d "$project_path" ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error project_not_found -- "$project"
      exit 1
    fi
    if [[ ! -f "$project_path/config_spec.json" ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error file_not_found -- "$project_path/config_spec.json"
      exit 1
    fi
  fi
done

# The helper keeps the specification here and writes numbered files in configs/.
cd "$project_path"
config_file="$(python3 "$ODEV_PATH/src/config_add.py" config_spec.json)" || exit $?
python3 "$ODEV_PATH/src/odev_messages.py" --success created_config "$config_file"
