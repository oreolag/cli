#!/bin/bash
set -euo pipefail

# example: odev update

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMAND="-"

# derive from SCRIPT_DIR
CLI_NAME="$(basename "$(dirname "$SCRIPT_DIR")")"
SUBCOMMAND="update"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$SCRIPT_DIR")"}"

# check command permissions
"$ODEV_PATH/src/is_allowed.sh" "$ODEV_PATH" "$SUBCOMMAND" || exit $?

# get hostname
url="${HOSTNAME}"
hostname="${url%%.*}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# constants
COLOR_PASSED=$($ODEV_PATH/src/constant_get.sh $ODEV_PATH COLOR_PASSED)
#ODEV_REPO="$(eval echo "$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github odev_repo)")"
ODEV_REPO=$($ODEV_PATH/src/constant_get.sh $ODEV_PATH ODEV_REPO)
TMP_PATH="$(eval echo "$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths tmp)")"

# check on tools
installed="$("$ODEV_PATH/src/required_tools_print.sh" "$ODEV_PATH" "gh")"
if [[ "$installed" == "0" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_tool gh
  exit 1
fi

# check on GitHub CLI
logged_in="$("$ODEV_PATH/src/gh_auth_status.sh")"
if [[ "$logged_in" == "0" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error login_failed gh
  exit 1
fi

# set KEY
KEY="$(printf '%s' "$SUBCOMMAND" | tr '[:lower:]' '[:upper:]')"

# read command description, command flags
command_description="$("$ODEV_PATH/src/cmd_description_read.sh" "$ODEV_PATH" "$KEY")"
mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")

# (maybe) print help
print_range="0"
print_default="0"
print_both="0"
"$ODEV_PATH/src/cmd_help_print.sh" --maybe \
  "$CLI_NAME" "$COMMAND" "$SUBCOMMAND" "$command_description" \
  "$print_range" "$print_default" "$print_both" \
  "${flags[@]}" -- "$@" && exit 0 || true

# parse and assign flags
flag="${1:-}"

# check on flags
if [[ -n "$flag" && "$flag" != "--main" && "$flag" != "-m" ]]; then
    python3 "$ODEV_PATH/src/odev_messages.py" --error unknown_flag -- "$flag"
    exit 1
fi

# confirm before updating
if [[ "$flag" == "--main" || "$flag" == "-m" ]]; then
  confirmation="$(python3 "$ODEV_PATH/src/odev_messages.py" --success confirm_update_main odev)" || exit 1
else
  confirmation="$(python3 "$ODEV_PATH/src/odev_messages.py" --success confirm_update odev)" || exit 1
fi
printf '%s' "$confirmation"
IFS= read -r answer || exit 0
case "$answer" in
  [yY]|[yY][eE][sS]) ;;
  *) exit 0 ;;
esac

# derived
CHECKOUT_PATH="$TMP_PATH/odev"

# remove first
sudo rm -rf -- "$CHECKOUT_PATH"
#sudo $ODEV_PATH/src/rm.sh "$ODEV_PATH" "$CHECKOUT_PATH"

# repository checkout
msg=""
ver=""
if [[ "$flag" == "--main" ]] || [[ "$flag" == "-m" ]]; then
  git clone --branch main "$ODEV_REPO" "$CHECKOUT_PATH"
  release_date="$(git -C "$CHECKOUT_PATH" log -1 --format=%cs)"
  msg="${COLOR_PASSED}✓${normal} odev updated: main"
  ver="main"
else
  if ! tag="$(gh release view --repo oreolag/cli --json tagName -q .tagName)" || [[ -z "$tag" ]]; then
    echo "Could not determine the latest stable odev release. Update stopped." >&2
    exit 1
  fi

  git clone --branch "$tag" "$ODEV_REPO" "$CHECKOUT_PATH"
  release_date="$(git -C "$CHECKOUT_PATH" log -1 --format=%cs)"
  msg="${COLOR_PASSED}✓${normal} odev updated: $tag"
  ver="$tag"
fi

# get submodules
git -C "$CHECKOUT_PATH" submodule update --init --recursive

# top level files
for f in LICENSE README.md RELEASE_DATE VERSION cli-removebg.png vars.yml odev_completion.sh submodules_update.sh; do
  if [[ -f "$CHECKOUT_PATH/$f" ]]; then
    sudo cp -f -- "$CHECKOUT_PATH/$f" "$ODEV_PATH/$f"
  fi
done

# compile and copy odev
sudo chmod +x "$CHECKOUT_PATH/odev.sh"
sudo mv "$CHECKOUT_PATH/odev.sh" "$CHECKOUT_PATH/odev"
sudo cp -f -- "$CHECKOUT_PATH/odev" "$ODEV_PATH/odev"

# cmd (keep user symlinks)
sudo mv "$ODEV_PATH/cmd" "$ODEV_PATH/cmd_tmp"
sudo cp -a "$CHECKOUT_PATH/cmd" "$ODEV_PATH/cmd"
folders=(create build program run validate delete)
for dir in "${folders[@]}"; do
  src="$ODEV_PATH/cmd_tmp/$dir"
  dst="$ODEV_PATH/cmd/$dir"
  [[ -d "$src" ]] || continue
  find "$src" -maxdepth 1 -type l | while read -r link; do
    target="$(readlink "$link")"
    # user symlinks do NOT start with ../../
    if [[ "$target" != ../../* ]]; then
      name="$(basename "$link")"
      if [[ ! -e "$dst/$name" ]]; then
        sudo cp -a "$link" "$dst/$name"
      fi
    fi
  done
done
sudo rm -rf -- "$ODEV_PATH/cmd_tmp"

# src
sudo rm -rf -- "$ODEV_PATH/src"
sudo cp -a "$CHECKOUT_PATH/src" "$ODEV_PATH/src"

# submodules
sudo rm -rf -- "$ODEV_PATH/submodules"
sudo cp -a "$CHECKOUT_PATH/submodules" "$ODEV_PATH/submodules"

# templates
sudo rm -rf -- "$ODEV_PATH/templates"
sudo cp -a "$CHECKOUT_PATH/templates" "$ODEV_PATH/templates"

# Install completion (system-wide)
sudo install -o root -g root -m 0644 \
  "$ODEV_PATH/odev_completion.sh" \
  /usr/share/bash-completion/completions/odev

# Add extended capabilities
sudo install -o root -g root -m 0440 \
  "$ODEV_PATH/src/odev-users" \
  /etc/sudoers.d/odev-users

sudo install -o root -g root -m 0440 \
  "$ODEV_PATH/src/odev-developers" \
  /etc/sudoers.d/odev-developers

sudo install -o root -g root -m 0440 \
  "$ODEV_PATH/src/odev-admins" \
  /etc/sudoers.d/odev-admins

# consolidate ownership
sudo "$ODEV_PATH/src/chown.sh" root root "$ODEV_PATH"

# update VERSION and RELEASE_DATE
echo "$ver" | sudo tee /opt/odev/VERSION >/dev/null
echo "$release_date" | sudo tee /opt/odev/RELEASE_DATE >/dev/null

# print 
echo -e "$msg"

# author: https://github.com/jmoya82
