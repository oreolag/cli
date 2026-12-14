#!/bin/bash

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="$(basename "$(dirname "$(dirname "$SCRIPT_DIR")")")"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$(dirname "$SCRIPT_DIR")")"}"

# check on booking configuration
"$ODEV_PATH/src/booking_available.sh" "$ODEV_PATH" --participant || exit $?
BOOKING_TIMEZONE="$(bash "$ODEV_PATH/src/booking_timezone.sh" "$ODEV_PATH")" || exit 1
export BOOKING_TIMEZONE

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

# validate supplied or completed start values
resolve_booking_date() {
  case "$1" in
    today) TZ="$BOOKING_TIMEZONE" date +%F ;;
    tomorrow) TZ="$BOOKING_TIMEZONE" date -d tomorrow +%F ;;
    *) printf '%s\n' "$1" ;;
  esac
}

validate_start_time() {
  local date="$1" start="$2" start_timestamp now
  if [[ "$start" == "now" ]]; then
    if [[ -n "$date" && "$date" != "$(TZ="$BOOKING_TIMEZONE" date +%F)" ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_start_time -- "$date" "$start"
      return 1
    fi
    return 0
  fi
  # validate start time (from flags or the interactive prompt)
  if [[ ! "$start" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_start_value -- "$start"
    return 1
  fi
  [[ -n "$date" ]] || return 0

  # validate the combined date and time in the booking timezone (odev targets Ubuntu)
  if [[ ! "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
     ! start_timestamp=$(TZ="$BOOKING_TIMEZONE" date -d "$date $start" +%s 2>/dev/null); then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_start_time -- "$date" "$start"
    return 1
  fi
  now=$(date +%s)
  if (( start_timestamp < now - now % 60 )); then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_start_time -- "$date" "$start"
    return 1
  fi
}

# parse flags
parsed_flags="$("$ODEV_PATH/src/cmd_parse.sh" --params "${flags[@]}" -- "$@")" || exit 1

# set the managed machine as the default target
booking_db="${BOOKING_DB_FILE:-}"
if [[ -z "$booking_db" ]]; then
  booking_db="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths booking)" || exit 1
fi
booking_db="${booking_db:-/opt/booking.yml}"
default_server="$(python3 "$ODEV_PATH/src/booking_is_server.py" --db "$booking_db" --participant --default-server)" || exit 1
if [[ "$default_server" == "-" ]]; then
  default_server="${ODEV_RESERVE_DEFAULT_SERVER:--}"
fi
if [[ "$default_server" != "-" ]]; then
  for i in "${!flags[@]}"; do
    if [[ "${flags[i]}" == server,* ]]; then
      flags[i]="${flags[i]%,*},$default_server"
    fi
  done
fi

# validate supplied input before asking for missing fields
supplied_date="today"
supplied_start=""
supplied_server=""
has_start=false
while IFS='=' read -r k v; do
  case "$k" in
    date) supplied_date="$v" ;;
    server) supplied_server="$v" ;;
    start) supplied_start="$v"; has_start=true ;;
  esac
done <<< "$parsed_flags"
if [[ -n "$supplied_server" ]]; then
  BOOKING_TIMEZONE="$(python3 "$ODEV_PATH/src/booking_is_server.py" --db "$booking_db" \
    --participant --server="$supplied_server" --timezone)" || exit 1
fi
if [[ "$has_start" == true ]]; then
  start_date=""
  if [[ -n "$supplied_server" ]]; then
    start_date="$(resolve_booking_date "$supplied_date")" || exit 1
  fi
  validate_start_time "$start_date" "$supplied_start" || exit 1
fi

# check supplied values first, then check each answer before the next question
for field in "" ${mandatory_flags//,/ }; do
  if [[ -n "$field" && "${V[$field]:--}" != "-" ]]; then
    continue
  fi
  # run interactive prompt
  if [[ "$field" == "start" ]]; then
    mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")
    if [[ "$(resolve_booking_date "$supplied_date")" != "$(TZ="$BOOKING_TIMEZONE" date +%F)" ]]; then
      read -r hour minute < <(TZ="$BOOKING_TIMEZONE" date '+%H %M')
      next_minutes=$(( (10#$hour * 60 + 10#$minute) / 5 * 5 + 5 ))
      printf -v default_start '%02d:%02d' "$(( next_minutes / 60 % 24 ))" "$(( next_minutes % 60 ))"
      for i in "${!flags[@]}"; do
        if [[ "${flags[i]}" == start,* ]]; then
          flags[i]="${flags[i]%,*},$default_start"
        fi
      done
    fi
  fi
  parsed_flags="$("$ODEV_PATH/src/cmd_prompt.sh" --required "$mandatory_flags" --field "$field" --params "${flags[@]}" -- "$parsed_flags")" || exit 1

  # read flags
  if [[ -n "$parsed_flags" ]]; then
    declare -A V
    while IFS='=' read -r k v; do
      V["$k"]="$v"
    done <<< "$parsed_flags"
  fi

  # assign flags
  duration=${V[duration]:--}
  server=${V[server]:--}
  shared=${V[shared]:--}
  start=${V[start]:--}

  # check on server and duration
  if [[ "$server" != "-" ]]; then
    BOOKING_TIMEZONE="$(python3 "$ODEV_PATH/src/booking_is_server.py" --db "$booking_db" \
      --participant --server="$server" --duration="$duration" --timezone)" || exit 1
  elif [[ ! "$duration" =~ ^0*[1-9][0-9]*[mh]$ ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_duration -- "$duration"
    exit 1
  fi
  date="$(resolve_booking_date "$supplied_date")" || exit 1

  # check on date
  if [[ ! "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
     ! booking_day=$(TZ="$BOOKING_TIMEZONE" date -d "$date" +%F 2>/dev/null) ||
     [[ "$booking_day" != "$date" ]] ||
     [[ "$server" != "-" && "$date" < "$(TZ="$BOOKING_TIMEZONE" date +%F)" ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_booking_date -- "$date"
    exit 1
  fi

  # check on start when supplied or answered
  if [[ "$server" != "-" && "$start" != "-" ]]; then
    validate_start_time "$date" "$start" || exit 1
  fi

  # check on shared users
  if [[ "$shared" != "-" ]]; then
    IFS=',' read -r -a shared_users <<< "$shared"
    # read drops a trailing empty field.
    if [[ "$shared" == *, ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_user ""
      exit 1
    fi
    for user in "${shared_users[@]}"; do
      user="${user#"${user%%[![:space:]]*}"}"
      user="${user%"${user##*[![:space:]]}"}"
      if [[ -z "$user" || "$user" == -* || "$user" == *[[:space:]]* ]] ||
         ! groups=$(id -nG -- "$user" 2>/dev/null) ||
         [[ " $groups " != *" odev-users "* ]]; then
        python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_user -- "$user"
        exit 1
      fi
    done
  fi
done

# create booking
python3 "$ODEV_PATH/booking/client.py" --odev-path "$ODEV_PATH" \
  --server "$server" --date "$date" --start "$start" \
  --duration "$duration" --shared "$shared" || exit 1

# refresh the user's Ansible inventory quietly after creating the reservation
"$ODEV_PATH/src/get_ansible_hosts.sh" "$(id -un)" >/dev/null 2>&1 || true

# refresh slurm.options quietly after creating the reservation
#"$ODEV_PATH/src/slurm_options_add.sh" >/dev/null 2>&1 || true
