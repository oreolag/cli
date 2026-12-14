#!/usr/bin/env bash

# Source this helper to populate slurm_options in the calling workflow.
# Options are data: one long Slurm option per line, not shell commands.

# inputs
options_file="${1:-}"
slurm_options=()

if [[ -z "$options_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_value -- "slurm.options path"
  return 1
fi
if [[ ! -f "$options_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error file_not_found -- "$options_file"
  return 1
fi
if [[ ! -r "$options_file" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error permission_denied -- "$options_file"
  return 1
fi

# read options without executing the file
while IFS= read -r option || [[ -n "$option" ]]; do
  option="${option#"${option%%[![:space:]]*}"}"
  option="${option%"${option##*[![:space:]]}"}"
  [[ -z "$option" || "$option" == \#* ]] && continue

  if [[ ! "$option" =~ ^--[a-z][a-z0-9-]*(=[^[:space:]]+)?$ ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- \
      "$options_file" "$option" "one --option=value or --flag per line"
    return 1
  fi

  option_name="${option%%=*}"
  case "$option_name" in
    --job-name|--output|--error|--chdir)
      python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- \
        "$options_file" "$option" "resource options; job name, log paths and working directory are managed by odev"
      return 1
      ;;
    --nodes|--ntasks|--ntasks-per-node|--cpus-per-task)
      if [[ "$option" != *=* || ! "${option#*=}" =~ ^[1-9][0-9]*$ ]]; then
        python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_value -- \
          "$option_name" "${option#*=}" "positive integer"
        return 1
      fi
      ;;
  esac

  slurm_options+=("$option")
done < "$options_file"

return 0
