#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   cmd_help_print.sh --maybe <CLI_NAME> <COMMAND> <SUBCOMMAND> <DESCRIPTION> \
#                     <print_range> <print_default> <print_both> \
#                     <param1> <param2> ... -- <argv...>
#     Output:
#       prints help and exits 0 if -h|--help is found in <argv...>
#       exits 2 if no help flag is found
#
#   cmd_help_print.sh <CLI_NAME> <COMMAND> <SUBCOMMAND> <DESCRIPTION> \
#                     <print_range> <print_default> <print_both> \
#                     <param1> <param2> ...
#     Output:
#       always prints help and exits 0

# ---------------------------------------
# Mode handling
# ---------------------------------------
mode="--print"
if [[ "${1:-}" == "--maybe" || "${1:-}" == "--print" ]]; then
  mode="$1"
  shift
fi

# ---------------------------------------
# Fixed arguments
# ---------------------------------------
CLI_NAME="$1"
#SUBCOMMAND="$2"
#COMMAND="$3"
COMMAND="$2"
SUBCOMMAND="$3"
COMMAND_DESCRIPTION="$4"
print_range="$5"
print_default="$6"
print_both="$7"
shift 7

# ---------------------------------------
# Read PARAMS until --
# ---------------------------------------
PARAMS=()
while [[ $# -gt 0 && "$1" != "--" ]]; do
  PARAMS+=("$1")
  shift
done

# Consume "--" if present
if [[ "${1:-}" == "--" ]]; then
  shift
fi

# Remaining args (original CLI argv)
ARGV=("$@")

# ---------------------------------------
# Maybe-mode: detect help flags
# ---------------------------------------
if [[ "$mode" == "--maybe" ]]; then
  found=0
  for a in "${ARGV[@]}"; do
    if [[ "$a" == "-h" || "$a" == "--help" ]]; then
      found=1
      break
    fi
  done
  [[ "$found" == "1" ]] || exit 2
fi

# ---------------------------------------
# Formatting
# ---------------------------------------
bold=$(tput bold 2>/dev/null || true)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0 2>/dev/null || true)

# ---------------------------------------
# Print help
# ---------------------------------------

echo "$COMMAND_DESCRIPTION."
echo ""

# usage
echo "${bold}USAGE:${normal}"
print_commands=false
if [[ "$COMMAND" == reserve && "$SUBCOMMAND" == "-" ]]; then
  echo "  $CLI_NAME $COMMAND"
  echo "  $CLI_NAME $COMMAND <command> [flags]"
  echo ""
  echo "${bold}COMMANDS:${normal}"
  print_commands=true
elif [ "$SUBCOMMAND" = "examine" ] || [ "$SUBCOMMAND" = "update" ]; then
  echo "  $CLI_NAME $SUBCOMMAND [flags]"
  echo ""
  echo "${bold}FLAGS:${normal}"
elif [[ "$COMMAND" == get && ( "$SUBCOMMAND" == ip || "$SUBCOMMAND" == mac ) ]]; then
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND --accel <index> [flags]"
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND --endata <index> [flags]"
  echo ""
  echo "${bold}FLAGS:${normal}"
elif [[ "$COMMAND" == gh && "$SUBCOMMAND" != "-" ]]; then
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND --playbooks"
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND --workflows"
  echo ""
  echo "${bold}FLAGS:${normal}"
elif [ "$COMMAND" = "create" ] && [ "$SUBCOMMAND" = "workflow" ]; then
  #echo "  $CLI_NAME $COMMAND $SUBCOMMAND [--fork] [flags]"
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND [flags]"
  echo ""
  echo "${bold}FLAGS:${normal}"
elif [ "$SUBCOMMAND" = "ifconfig" ]; then
  echo "  $CLI_NAME $SUBCOMMAND [flags]"
  echo ""
  echo "${bold}FLAGS:${normal}"
elif [ ! "$COMMAND" = "" ] && [ "$SUBCOMMAND" = "-" ]; then
  print_commands=true
  # cmd/create.sh
  #usage="${CLI_NAME} ${COMMAND}"
  echo "  $CLI_NAME $COMMAND [command]"
  echo ""
  echo "${bold}COMMANDS:${normal}"
elif [ ! "$COMMAND" = "" ] && [ ! "$SUBCOMMAND" = "" ]; then
  # cmd/create/playbook.sh
  #usage="${CLI_NAME} ${COMMAND} ${SUBCOMMAND}"
  echo "  $CLI_NAME $COMMAND $SUBCOMMAND [flags]"
  echo ""
  echo "${bold}FLAGS:${normal}"
fi

# Empty flag lists share the same message; command groups list commands instead.
if [[ "$SUBCOMMAND" != "-" && ${#PARAMS[@]} -eq 0 ]]; then
  echo "  This command has no flags."
fi

# Size the flag column to fit the longest option, keeping the usual minimum.
flag_width=10
for p in ${PARAMS[@]+"${PARAMS[@]}"}; do
  [[ "$p" == *,* ]] || continue
  name="${p%%,*}"
  if [[ ${#name} -gt $flag_width ]]; then
    flag_width=${#name}
  fi
done

# print commands or flags
for p in ${PARAMS[@]+"${PARAMS[@]}"}; do
  if [[ "$p" == --flags ]]; then
    echo ""
    echo "${bold}FLAGS:${normal}"
    print_commands=false
    continue
  fi
  IFS=',' read -r name short desc range def <<< "$p"

  [[ "$range" == "-" ]] && range=""
  [[ "$def" == "-" ]] && def=""

  suffix=""
  if [[ "$print_both" == "1" ]]; then
    if [[ -n "$range" && -n "$def" ]]; then
      suffix=" ($range, default: $def)"
    elif [[ -n "$range" ]]; then
      suffix=" ($range)"
    elif [[ -n "$def" ]]; then
      suffix=" (default: $def)"
    fi
  else
    if [[ "$print_range" == "1" && -n "$range" ]]; then
      suffix+=" ($range)"
    fi
    if [[ "$print_default" == "1" && -n "$def" ]]; then
      if [[ -n "$suffix" ]]; then
        suffix="${suffix%)}"
        suffix+=", default: $def)"
      else
        suffix=" (default: $def)"
      fi
    fi
  fi

  if [[ "$print_commands" == true ]]; then
    # Command readers return a space-separated name and description.
    read -r name desc <<< "$p"
    printf "  %-16s %s\n" "$name" "$desc"
  elif [[ -n "$COMMAND" && -n "$SUBCOMMAND" ]]; then
    if [[ -n "$short" ]]; then
      printf "  -%-1s, --%-*s %s%s\n" "$short" "$flag_width" "$name" "$desc" "$suffix"
    else
      printf "      --%-*s %s%s\n" "$flag_width" "$name" "$desc" "$suffix"
    fi
  fi
done

echo ""
echo "${bold}INHERITED FLAGS:${normal}"
printf "  -%-1s, --%-*s %s\n" "h" "$flag_width" "help" "Show this help"


# Display creator credit only for the official workflow selected by the CLI.
case "$COMMAND" in
  create|build|program|run|delete|validate)
    help_odev_path="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    if workflow_script="$(bash "$help_odev_path/src/workflow_command_path.sh" "$help_odev_path" "$COMMAND" "$SUBCOMMAND" 2>/dev/null)" &&
       workflow_target="$(readlink -f "$workflow_script" 2>/dev/null)" &&
       [[ "$workflow_target" == "$help_odev_path/submodules/workflows/$SUBCOMMAND/"* ]]; then
      author_file="$(dirname "$workflow_target")/GITHUB_USERNAME"
      if [[ -f "$author_file" ]]; then
        author="$(head -n 1 "$author_file")"
        if [[ -n "$author" ]]; then
          printf '\nCreated by %s%s%s\n' "$bold" "$author" "$normal"
        fi
      fi
    fi
    ;;
esac
