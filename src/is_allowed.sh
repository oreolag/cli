#!/bin/bash

ODEV_PATH=$1
command=$2

# get username
username="$(id -un)"

# command rules
case "$command" in
  set)
    is_booking=$("$ODEV_PATH/src/is_server.sh" "$ODEV_PATH" booking) || exit $?
    if [ "$is_booking" = "1" ]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error command_not_available -- "odev set"
      exit 1
    fi
    ;;
  update)
    is_odev_admin=$("$ODEV_PATH/src/is_member.sh" "$username" odev-admins) || exit $?
    if [ "$is_odev_admin" != "1" ]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error command_not_available -- "odev update"
      exit 1
    fi
    ;;
esac

exit 0
