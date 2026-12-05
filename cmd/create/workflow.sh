#!/bin/bash

# example: odev create workflow --name fft

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBCOMMAND="$(basename "${BASH_SOURCE[0]}" .sh)"

# derive from SCRIPT_DIR
CLI_NAME="$(basename "$(dirname "$(dirname "$SCRIPT_DIR")")")"
COMMAND="$(basename "$SCRIPT_DIR")"
ODEV_PATH="${ODEV_PATH:-"$(dirname "$SCRIPT_DIR")"}"

# get hostname
url="${HOSTNAME}"
hostname="${url%%.*}"

# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# constants
#COLOR_PASSED=$($ODEV_PATH/src/constant_get.sh $ODEV_PATH COLOR_PASSED)
GITHUB_PUSH_BRANCH="$(eval echo "$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github push_branch_workflows)")"
WORKFLOW_COMMAND_PATH="$ODEV_PATH/users/$(id -un)/workflows"
WORKFLOWS_PATH="$ODEV_PATH/submodules/workflows"
WORKFLOWS_TEMPLATE_PATH="$ODEV_PATH/templates/workflows"
WORKFLOWS_USER_PATH="$(python3 "$ODEV_PATH/src/odev_path.py" workflows)" || exit 1

# check on users
is_odev_developer=$($ODEV_PATH/src/is_member.sh $USER odev-developers)
if [ "$is_odev_developer" = "0" ]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error permission_denied "$USER"
  exit 1
fi

# check on tools
installed="$("$ODEV_PATH/src/required_tools_print.sh" "$ODEV_PATH" "gh")"
if [[ "$installed" == "0" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error missing_tool gh
fi

# check on GitHub CLI
#logged_in="$("$ODEV_PATH/src/gh_auth_status.sh")"
#if [[ "$logged_in" == "0" ]]; then
#  echo "Login failed: gh"
#  exit 1
#fi

# set KEY
KEY="$(printf '%s_%s' "$COMMAND" "$SUBCOMMAND" | tr '[:lower:]' '[:upper:]')"

# read command description, command flags, mandatory flags
command_description="$("$ODEV_PATH/src/cmd_description_read.sh" "$ODEV_PATH" "$KEY")"
mapfile -t flags < <("$ODEV_PATH/src/cmd_flags_read.sh" "$ODEV_PATH" "$KEY")
mandatory_flags="$("$ODEV_PATH/src/cmd_mandatory_flags_read.sh" "$ODEV_PATH" "$KEY")"

# check on mandatory_flags (remove push)
if [[ -f "$WORKFLOWS_USER_PATH/GITHUB_FORK" ]]; then
  mandatory_flags="name"
fi

# (maybe) print help
print_range="0"
print_default="0"
print_both="0"
"$ODEV_PATH/src/cmd_help_print.sh" --maybe \
  "$CLI_NAME" "$COMMAND" "$SUBCOMMAND" "$command_description" \
  "$print_range" "$print_default" "$print_both" \
  "${flags[@]}" -- "$@" && exit 0 || true

# check on GitHub CLI
logged_in="$("$ODEV_PATH/src/gh_auth_status.sh")"
if [[ "$logged_in" == "0" ]]; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error login_failed gh
  exit 1
fi

# check on existing folder
"$ODEV_PATH/src/odev_path_check.sh" "$WORKFLOWS_USER_PATH" write || exit 1

# parse flags
parsed_flags="$("$ODEV_PATH/src/cmd_parse.sh" --params "${flags[@]}" -- "$@")" || exit 1

# check supplied values first, then check each answer before the next question
declare -A V=()
for field in "" ${mandatory_flags//,/ }; do
  if [[ -n "$field" && "${V[$field]:--}" != "-" ]]; then
    continue
  fi
  # run interactive prompt
  parsed_flags="$("$ODEV_PATH/src/cmd_prompt.sh" --required "$mandatory_flags" --field "$field" --params "${flags[@]}" -- "$parsed_flags")" || exit 1

  # read flags
  if [[ -n "$parsed_flags" ]]; then
    while IFS='=' read -r k v; do
      V["$k"]="$v"
    done <<< "$parsed_flags"
  fi

  # assign flags
  name=${V[name]:--}
  template=${V[template]:--}

  # replace spaces with "_"
  name="${name// /_}"

  # check on template
  template_path=""
  if [ ! "$template" = "-" ]; then
    if [[ -d "$WORKFLOWS_USER_PATH/$template" ]]; then
      template_path="$WORKFLOWS_USER_PATH/$template"
    elif [[ -d "$WORKFLOWS_PATH/$template" ]]; then
      template_path="$WORKFLOWS_PATH/$template"
    else
      # this is in fact an existing workflow
      python3 "$ODEV_PATH/src/odev_messages.py" --error template_not_found "$template"
      exit 1
    fi
  fi

  if [[ "$name" != "-" ]]; then
    # check on name
    if [[ ! "$name" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error invalid_workflow_name "$name"
      exit 1
    fi

    # check if workflow name exists (local)
    if [[ -d "$WORKFLOWS_PATH/$name" ]] || \
       [[ -f "$ODEV_PATH/cmd/create/$name.sh" && ! -L "$ODEV_PATH/cmd/create/$name.sh" ]] || \
       [[ -d "$WORKFLOWS_USER_PATH/$name" ]] || \
       [[ -e "$WORKFLOW_COMMAND_PATH/create/$name.sh" ]] || \
       [[ -L "$WORKFLOW_COMMAND_PATH/create/$name.sh" ]]; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error workflow_already_exists "$name"
      exit 1
    fi

    # get GitHub user
    github_user="$(gh api user --jq .login)" || exit 1

    # check if workflow name exists (oreolag/workflows default branch)
    folders="$(gh api repos/oreolag/workflows/contents --jq '.[] | select(.type == "dir") | .name')" || exit 1

    if grep -Fxq -- "$name" <<< "$folders"; then
      python3 "$ODEV_PATH/src/odev_messages.py" --error workflow_already_exists "$name"
      exit 1
    fi
  fi
done

# check on ~/odev
odev_path="$(dirname "$WORKFLOWS_USER_PATH")"
if [[ ! -d "$odev_path" ]]; then
  mkdir -p "$odev_path"
fi

# create a fork
if [[ ! -d "$WORKFLOWS_USER_PATH" ]]; then
  # change directory
  cd "$odev_path"

  # check repo existence and validity
  if gh repo view "${github_user}/workflows" >/dev/null 2>&1; then
    # repo exists → check if valid fork
    if gh api "repos/${github_user}/workflows" \
        --jq '.fork and .parent.full_name == "oreolag/workflows"' | grep -q true; then
      :  # valid fork → continue
    else
      python3 "$ODEV_PATH/src/odev_messages.py" --error repository_already_exists "$github_user/workflows"
      exit 1
    fi
  else
    # repo does not exist → create fork
    printf "Create fork '%s/workflows'? [y/N]: " "$github_user"
    IFS= read -r answer || exit 0
    case "$answer" in
      [yY]|[yY][eE][sS]) ;;
      *) exit 0 ;;
    esac
    gh repo fork oreolag/workflows --clone=false || exit 1
  fi
  
  # always clone
  git clone "https://github.com/${github_user}/workflows.git" workflows
  cd workflows
  if ! git remote | grep -qx upstream; then
    git remote add upstream https://github.com/oreolag/workflows.git
  fi

  # -----------------------------
  # FIX: ensure branch is synced
  # -----------------------------
  git checkout -b "$GITHUB_PUSH_BRANCH" || git checkout "$GITHUB_PUSH_BRANCH"
  if git ls-remote --exit-code --heads origin "$GITHUB_PUSH_BRANCH" >/dev/null 2>&1; then
    git pull origin "$GITHUB_PUSH_BRANCH" --rebase
  fi
  git push -u origin "$GITHUB_PUSH_BRANCH" || true


fi

# recreate symlinks when possible
scripts=(create build program run validate delete)
for d in "$WORKFLOWS_USER_PATH"/*; do
  [[ -d "$d" ]] || continue
  name_i="$(basename "$d")"
  [[ -d "$WORKFLOWS_PATH/$name_i" ]] && continue

  for script in "${scripts[@]}"; do
    src="$WORKFLOWS_USER_PATH/$name_i/$script.sh"
    dst="$WORKFLOW_COMMAND_PATH/$script/$name_i.sh"

    [[ -e "$src" ]] || continue

    if [[ ! -e "$dst" && ! -L "$dst" ]]; then
      sudo -n "$ODEV_PATH/src/ln_s.sh" "$ODEV_PATH" "$src" "$dst" || {
        python3 "$ODEV_PATH/src/odev_messages.py" --error link_creation_failed "$dst"
        exit 1
      }
    fi
  done
done

# check if workflow name exists (fork configured branch)
folders="$(gh api "repos/$github_user/workflows/contents?ref=$GITHUB_PUSH_BRANCH" \
  --jq '.[] | select(.type == "dir") | .name')" || exit 1

if grep -Fxq -- "$name" <<< "$folders"; then
  python3 "$ODEV_PATH/src/odev_messages.py" --error workflow_already_exists "$name"
  exit 1
fi

# create workflow name folder
mkdir -p "$WORKFLOWS_USER_PATH/$name"
cd "$WORKFLOWS_USER_PATH/$name"

# copy from existing workflow/template
if [ ! "$template" = "-" ]; then
  # this is in fact an existing workflow
  #cp -r "$WORKFLOWS_USER_PATH/$template"/* .
  cp -r "$template_path"/* .

  # replace in cmd_spec.sh
  sed -i "s/_${template^^}_/_${name^^}_/g" "$WORKFLOWS_USER_PATH/$name/cmd_spec.sh"
else
  #cp -r "$WORKFLOWS_TEMPLATE_PATH"/* .
  cp "$WORKFLOWS_TEMPLATE_PATH"/cmd_spec.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/create.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/build.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/program.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/program.yml .
  cp "$WORKFLOWS_TEMPLATE_PATH"/run.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/validate.sh .
  cp "$WORKFLOWS_TEMPLATE_PATH"/delete.sh .
fi

# Credit the creator of this new workflow, including when using a template.
printf '%s\n' "$github_user" > "$WORKFLOWS_USER_PATH/$name/GITHUB_USERNAME" || exit 1

# Older workflow templates locate their specification through the shared link.
for script in create build program run validate delete; do
  sed -i 's|^CLI_NAME=.*|CLI_NAME="odev"|' "$WORKFLOWS_USER_PATH/$name/$script.sh"
  sed -i 's|readlink -f "$ODEV_PATH/cmd/$COMMAND/$SUBCOMMAND.sh"|readlink -f "${BASH_SOURCE[0]}"|g' "$WORKFLOWS_USER_PATH/$name/$script.sh"
done

# replace WFNAME (and _COMMAND_)
sed -i "s/WFNAME/${name^^}/g" "$WORKFLOWS_USER_PATH/$name/cmd_spec.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/create.sh"
sed -i "s/_COMMAND_/create/g" "$WORKFLOWS_USER_PATH/$name/create.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/build.sh"
sed -i "s/_COMMAND_/build/g" "$WORKFLOWS_USER_PATH/$name/build.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/program.sh"
sed -i "s/_COMMAND_/program/g" "$WORKFLOWS_USER_PATH/$name/program.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/program.yml"
sed -i "s/_COMMAND_/program/g" "$WORKFLOWS_USER_PATH/$name/program.yml"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/run.sh"
sed -i "s/_COMMAND_/run/g" "$WORKFLOWS_USER_PATH/$name/run.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/validate.sh"
sed -i "s/_COMMAND_/validate/g" "$WORKFLOWS_USER_PATH/$name/validate.sh"
sed -i "s/WFNAME/${name}/g" "$WORKFLOWS_USER_PATH/$name/delete.sh"
sed -i "s/_COMMAND_/delete/g" "$WORKFLOWS_USER_PATH/$name/delete.sh"

# create symlinks
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/create.sh" "$WORKFLOW_COMMAND_PATH/create/$name.sh"
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/build.sh" "$WORKFLOW_COMMAND_PATH/build/$name.sh"
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/program.sh" "$WORKFLOW_COMMAND_PATH/program/$name.sh"
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/run.sh" "$WORKFLOW_COMMAND_PATH/run/$name.sh"
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/validate.sh" "$WORKFLOW_COMMAND_PATH/validate/$name.sh"
sudo $ODEV_PATH/src/ln_s.sh "$ODEV_PATH" "$WORKFLOWS_USER_PATH/$name/delete.sh" "$WORKFLOW_COMMAND_PATH/delete/$name.sh"

# commit the new workflow files
cd "$WORKFLOWS_USER_PATH"
#if [ "$fork" = "1" ]; then
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "GITHUB_USERNAME" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "build.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "cmd_spec.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "delete.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "create.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "program.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "program.yml" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "run.sh" --comment "First commit"
  ODEV_PATH="$ODEV_PATH" "$ODEV_PATH/src/workflows_github_push.sh" --workflow "$name" --file "validate.sh" --comment "First commit"
#fi

# print
python3 "$ODEV_PATH/src/odev_messages.py" --success created_workflow "$name"

# author: https://github.com/jmoya82
