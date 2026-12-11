#!/usr/bin/env bash
#
# Bash completion for odev
#

# ------------------------------------------------------------
# Resolve odev root directory
# ------------------------------------------------------------
_odev_script_dir() {
  local odev_path
  odev_path="$(command -v odev 2>/dev/null || true)"

  if [[ -n "${ODEV_PATH:-}" && -d "$ODEV_PATH" ]]; then
    echo "$ODEV_PATH"
    return
  fi

  if [[ -n "$odev_path" && -e "$odev_path" ]]; then
    echo "$(cd "$(dirname "$odev_path")" && pwd)"
    return
  fi

  pwd
}

# ------------------------------------------------------------
# Filesystem-based commands
# ------------------------------------------------------------
_odev_list_commands() {
  local root="$1"
  find "$root" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort
}

_odev_list_subcommands() {
  local root="$1"
  local cmd="$2"
  local candidate name resolved
  for candidate in "$root/$cmd/"*.sh "$root/../users/$(id -un)/workflows/$cmd/"*.sh; do
    [[ -f "$candidate" ]] || continue
    name="${candidate##*/}"
    name="${name%.sh}"
    resolved="$("$root/../src/workflow_command_path.sh" "$root/.." "$cmd" "$name")" || continue
    [[ -f "$resolved" ]] && printf '%s\n' "$name"
  done | sort -u
}

# ------------------------------------------------------------
# Load flags definitions
# ------------------------------------------------------------
_odev_source_flags() {
  local base="$1"
  local KEY
  KEY="$(printf '%s' "${2:-GENERAL}" | tr '[:lower:]' '[:upper:]')"

  #if [[ -f "$base/src/command_flags.sh" ]]; then
  #  # shellcheck source=/dev/null
  #  source "$base/src/command_flags.sh"
  #  return 0
  #fi

  if [[ -f "$base/src/cmd_spec.sh" ]]; then
    # shellcheck source=/dev/null
    source "$base/src/cmd_spec.sh" || return 1
    return 0
  fi

  return 0
}

# ------------------------------------------------------------
# Completion function
# ------------------------------------------------------------
_odev_completions() {

  # only allow odev-users (similar to is_member.sh)
  if ! getent group "odev-users" | grep -q "$USER"; then
    COMPREPLY=()
    return 0
  fi

  local cur prev words cword
  _init_completion -n : || return

  local base root
  base="$(_odev_script_dir)"
  root="$base/cmd"

  # Project names need only the data path, not workflow flag metadata.
  if [[ $cword -ge 3 && "${words[2]:-}" == "python" &&
        ( "$prev" == "--project" || "$prev" == "-p" ) ]]; then
    case "${words[1]}" in
      run|build|delete)
        local python_projects_path candidate project
        COMPREPLY=()
        python_projects_path="$(python3 "$base/src/odev_path.py" projects 2>/dev/null)" || return 0
        for candidate in "$python_projects_path/python/"*/; do
          [[ -d "$candidate" ]] || continue
          project="${candidate%/}"
          project="${project##*/}"
          [[ "$project" == "$cur"* ]] && COMPREPLY+=("$project")
        done
        return 0
        ;;
    esac
  fi

  _odev_source_flags "$base" "${words[1]:-GENERAL}" || return 0

  # -----------------------------
  # Global flags (odev --<TAB>)
  # -----------------------------
  if [[ $cword -eq 1 && "$cur" == -* ]]; then
    COMPREPLY=( $(compgen -W "--help -h --version -v" -- "$cur") )
    return 0
  fi

  # -----------------------------
  # Top-level commands (odev <TAB>)
  # -----------------------------
  if [[ $cword -eq 1 ]]; then
    local extra_cmds="examine update ifconfig"
    local cmds
    cmds="$(_odev_list_commands "$root") $extra_cmds"
    COMPREPLY=( $(compgen -W "$cmds" -- "$cur") )
    return 0
  fi

  # -----------------------------
  # Always offer --help/-h for top-level commands (odev <cmd> --<TAB>)
  # Also support flags for single-command scripts like:
  #   odev examine --<TAB>
  # -----------------------------
  if [[ $cword -eq 2 && "$cur" == -* ]]; then
    local cmd="${words[1]}"
    local script="$root/${cmd}.sh"

    if [[ -f "$script" ]]; then
      local cmd_u varname
      cmd_u="$(printf '%s' "$cmd" | tr '[:lower:]' '[:upper:]')"
      varname="${cmd_u}_FLAGS"

      local -a flags=()
      if eval "[[ \${#${varname}[@]} -gt 0 ]]"; then
        eval "flags=(\"\${${varname}[@]}\")"
      fi

      local -a opts=(--help -h)
      local entry name short rest
      for entry in "${flags[@]}"; do
        IFS=',' read -r name short rest <<< "$entry"
        [[ -n "$name" ]] && opts+=("--$name")
        [[ -n "$short" ]] && opts+=("-$short")
      done

      COMPREPLY=( $(compgen -W "${opts[*]}" -- "$cur") )
      return 0
    fi

    COMPREPLY=( $(compgen -W "--help -h" -- "$cur") )
    return 0
  fi

  # -----------------------------
  # Subcommands (odev <cmd> <TAB>)
  # -----------------------------
  if [[ $cword -eq 2 ]]; then
    local cmd="${words[1]}"
    COMPREPLY=( $(compgen -W "$(_odev_list_subcommands "$root" "$cmd")" -- "$cur") )
    return 0
  fi

  # Optional execution backend for Python project creation.
  if [[ $cword -ge 3 && "${words[1]}" == "create" && "${words[2]}" == "python" &&
        ( "$prev" == "--backend" || "$prev" == "-b" ) ]]; then
    COMPREPLY=( $(compgen -W "local slurm" -- "$cur") )
    return 0
  fi

  # Server names from CMDB files containing hardware inventory.
  if [[ $cword -ge 3 && "${words[1]}" == "examine" &&
        ( "$prev" == "--server" || "$prev" == "-s" ) ]]; then
    local cmdb_path servers
    cmdb_path="$("$base/src/read_yml.py" --db "$base/vars.yml" paths cmdb 2>/dev/null)" || return 0
    servers="$(python3 - "$cmdb_path" 2>/dev/null <<'PYCMDB'
import sys
from pathlib import Path
import yaml

root = Path(sys.argv[1])
names = set()
for path in sorted([*root.glob("*.yml"), *(root / "cmdb").glob("*.yml")]):
    try:
        data = yaml.safe_load(path.read_text())
        if isinstance(data, dict) and isinstance(data.get("devices"), dict) and "cpu" in data["devices"]:
            names.add(path.stem)
    except (OSError, ValueError, yaml.YAMLError):
        continue
print("\n".join(sorted(names)))
PYCMDB
    )"
    COMPREPLY=( $(compgen -W "$servers" -- "$cur") )
    return 0
  fi

  # Users for reservation sharing, including comma-separated lists.
  if [[ $cword -ge 4 && "${words[1]}" == "reserve" &&
        ( ( "${words[2]}" == "add" && "$prev" == "--shared" ) ||
          ( "${words[2]}" == "share" && ( "$prev" == "--add" || "$prev" == "-a" || "$prev" == "--remove" ) ) ) ]]; then
    local group_entry group_gid members candidate prefix="" partial="$cur"
    group_entry="$(getent group odev-users 2>/dev/null)" || group_entry=""
    IFS=: read -r _ _ group_gid members <<< "$group_entry"
    if [[ "$cur" == *,* ]]; then
      prefix="${cur%,*},"
      partial="${cur##*,}"
    fi
    COMPREPLY=()
    while IFS= read -r candidate; do
      [[ -n "$candidate" && "$candidate" == "$partial"* ]] || continue
      [[ ",$prefix" == *",$candidate,"* ]] && continue
      COMPREPLY+=("$prefix$candidate")
    done < <({
      printf '%s\n' "$members" | tr ',' '\n'
      if [[ -n "$group_gid" ]]; then
        getent passwd 2>/dev/null | awk -F: -v gid="$group_gid" '$4 == gid { print $1 }'
      fi
    } | sort -u)
    return 0
  fi

  # Relative dates for reservation listing.
  if [[ $cword -ge 4 && "${words[1]}" == "reserve" && "${words[2]}" == "list" && ( "$prev" == "--date" || "$prev" == "-d" ) ]]; then
    COMPREPLY=( $(compgen -W "today tomorrow yesterday" -- "$cur") )
    return 0
  fi

  # Relative dates for new reservations.
  if [[ $cword -ge 4 && "${words[1]}" == "reserve" && "${words[2]}" == "add" && ( "$prev" == "--date" || "$prev" == "-d" ) ]]; then
    COMPREPLY=( $(compgen -W "today tomorrow" -- "$cur") )
    return 0
  fi

  # Reservable servers from the deployed booking inventory.
  if [[ $cword -ge 4 && "${words[1]}" == "reserve" && "${words[2]}" == "add" && ( "$prev" == "--server" || "$prev" == "-s" ) ]]; then
    local servers
    servers="$(python3 - "$base" "${BOOKING_DB_FILE:-}" 2>/dev/null <<'PY'
import sys
from pathlib import Path
import yaml

base = Path(sys.argv[1])
sys.path.insert(0, str(base / "src"))
from booking_is_server import load_inventory

path = sys.argv[2]
if not path:
    with (base / "vars.yml").open() as stream:
        path = yaml.safe_load(stream)["paths"].get("booking") or "/opt/booking.yml"
inventory = load_inventory(path)
print("\n".join(sorted({server for entry in inventory["servers"] for server in entry["managed_servers"]})))
PY
    )"
    COMPREPLY=( $(compgen -W "$servers" -- "$cur") )
    return 0
  fi

  # Config creation: workflow/project folders, including manually created projects.
  if [[ $cword -ge 3 && "${words[1]}" == "create" && "${words[2]}" == "config" &&
        ( "$prev" == "--workflow" || "$prev" == "-w" ||
          "$prev" == "--project" || "$prev" == "-p" ) ]]; then
    local config_projects_path config_folder config_candidate config_name config_workflow="" config_i
    COMPREPLY=()
    config_projects_path="$(python3 "$base/src/odev_path.py" projects 2>/dev/null)" || return 0
    config_folder="$config_projects_path"
    if [[ "$prev" == "--project" || "$prev" == "-p" ]]; then
      for (( config_i=3; config_i < cword; config_i++ )); do
        case "${words[config_i]}" in
          --workflow|-w)
            config_workflow="${words[config_i+1]:-}"
            ;;
          --workflow=*)
            config_workflow="${words[config_i]#--workflow=}"
            ;;
        esac
      done
      [[ "$config_workflow" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]] || return 0
      config_folder="$config_projects_path/$config_workflow"
    fi
    for config_candidate in "$config_folder/"*/; do
      [[ -d "$config_candidate" ]] || continue
      config_name="${config_candidate%/}"
      config_name="${config_name##*/}"
      [[ "$config_name" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]] || continue
      [[ "$config_name" == "$cur"* ]] && COMPREPLY+=("$config_name")
    done
    return 0
  fi

  # Python Slurm launch modes and NUMA indices declared for the current worker.
  if [[ $cword -ge 3 && "${words[1]}" == "run" && "${words[2]}" == "python" ]]; then
    if [[ "$prev" == "--slurm" || "$prev" == "-s" ]]; then
      COMPREPLY=( $(compgen -W "srun sbatch" -- "$cur") )
      return 0
    fi
    if [[ "$prev" == "--numa" ]]; then
      local numa_cmdb_path numa_hostname numa_indices
      COMPREPLY=()
      numa_cmdb_path="$("$base/src/read_yml.py" --db "$base/vars.yml" paths cmdb 2>/dev/null)" || return 0
      numa_hostname="${HOSTNAME:-$(hostname -s)}"
      numa_hostname="${numa_hostname%%.*}"
      numa_indices="$(python3 - "${CMDB_DB_FILE:-$numa_cmdb_path/$numa_hostname.yml}" 2>/dev/null <<'PYNUMA'
from pathlib import Path
import sys
import yaml

server = yaml.safe_load(Path(sys.argv[1]).read_text())
entries = server.get("devices", {}).get("cpu", {}).get("numa", [])
print("\n".join(str(index) for index in sorted({entry["id"] for entry in entries
    if isinstance(entry, dict) and type(entry.get("id")) is int and entry["id"] >= 0})))
PYNUMA
      )" || return 0
      COMPREPLY=( $(compgen -W "$numa_indices" -- "$cur") )
      return 0
    fi
  fi

  # Python experiment indices from the selected project's existing configs.
  if [[ $cword -ge 3 && "${words[1]}" == "run" && "${words[2]}" == "python" &&
        ( "$prev" == "--config" || "$prev" == "-c" ) ]]; then
    local python_project="" python_projects_path python_indices python_i
    COMPREPLY=()
    for (( python_i=3; python_i < cword; python_i++ )); do
      case "${words[python_i]}" in
        --project|-p) python_project="${words[python_i+1]:-}" ;;
        --project=*) python_project="${words[python_i]#--project=}" ;;
      esac
    done
    [[ "$python_project" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]] || return 0
    python_projects_path="$(python3 "$base/src/odev_path.py" projects 2>/dev/null)" || return 0
    python_indices="$(python3 - "$python_projects_path/python/$python_project/configs" 2>/dev/null <<'PYCONFIG'
from collections import Counter
from pathlib import Path
import re
import sys

indices = Counter()
for path in Path(sys.argv[1]).glob("config_*.json"):
    match = re.fullmatch(r"config_([0-9]+)\.json", path.name)
    if path.is_file() and match and int(match[1]) > 0:
        indices[int(match[1])] += 1
print("\n".join(str(index) for index in sorted(indices) if indices[index] == 1))
PYCONFIG
    )" || return 0
    COMPREPLY=( $(compgen -W "$python_indices" -- "$cur") )
    return 0
  fi

  # Generated inventory groups and hosts for playbooks, MTU and workflow programming.
  if [[ $cword -ge 3 && "$prev" == "--hosts" &&
        ( ( "${words[1]}" == "run" && "${words[2]}" == "playbook" ) ||
          ( "${words[1]}" == "set" && "${words[2]}" == "mtu" ) ||
          "${words[1]}" == "program" ) ]]; then
    local inventory="$INVENTORY_PATH/hosts_$(id -un)" host_names=""
    if [[ -r "$inventory" ]]; then
      host_names="$(awk '
        /^[[:space:]]*($|#|;)/ { next }
        /^[[:space:]]*\[/ { skip = ($0 ~ /:(vars|children)[[:space:]]*\]/); next }
        !skip { print $1 }
      ' "$inventory")"
    fi
    COMPREPLY=( $(compgen -W "$(printf '%s\n' local remote all $host_names | sort -u)" -- "$cur") )
    return 0
  fi

  # Playbook names from the user's configured checkout.
  if [[ $cword -ge 3 && ( "${words[1]}" == "run" || "${words[1]}" == "delete" ) && "${words[2]}" == "playbook" &&
        ( "$prev" == "--name" || "$prev" == "-n" ) ]]; then
    local candidate name
    COMPREPLY=()
    for candidate in "$PLAYBOOKS_USER_PATH/"*.yml; do
      [[ -f "$candidate" ]] || continue
      name="${candidate##*/}"
      [[ "$name" == *_vars.yml ]] && continue
      name="${name%.yml}"
      [[ "$name" == "$cur"* ]] && COMPREPLY+=("$name")
    done
    return 0
  fi

  # Workflow names from the user's configured checkout.
  if [[ $cword -ge 3 && "${words[1]}" == "delete" && "${words[2]}" == "workflow" &&
        ( "$prev" == "--name" || "$prev" == "-n" ) ]]; then
    local candidate name
    COMPREPLY=()
    for candidate in "$WORKFLOWS_USER_PATH/"*/; do
      [[ -d "$candidate" ]] || continue
      name="${candidate%/}"
      name="${name##*/}"
      [[ "$name" == "$cur"* ]] && COMPREPLY+=("$name")
    done
    return 0
  fi

  # Existing project names for workflow actions.
  if [[ $cword -ge 3 && ( "$prev" == "--name" || "$prev" == "-n" ) &&
        "${words[2]}" != "python" &&
        "${words[2]}" != "playbook" && "${words[2]}" != "workflow" ]]; then
    case "${words[1]}" in
      run|build|program|validate|delete)
        local projects_path candidate name
        COMPREPLY=()
        projects_path="$(python3 "$base/src/odev_path.py" projects 2>/dev/null)" || return 0
        for candidate in "$projects_path/${words[2]}/"*/; do
          [[ -d "$candidate" ]] || continue
          name="${candidate%/}"
          name="${name##*/}"
          [[ "$name" == "$cur"* ]] && COMPREPLY+=("$name")
        done
        return 0
        ;;
    esac
  fi

  # -----------------------------
  # Subcommand flags (odev <cmd> <subcmd> --<TAB>)
  # -----------------------------
  if [[ $cword -ge 3 && "$cur" == -* ]]; then
    local cmd="${words[1]}"
    local subcmd="${words[2]}"

    # build uppercase variable name: e.g. VALIDATE_NCCL_FLAGS
    local cmd_u sub_u varname
    cmd_u="$(printf '%s' "$cmd" | tr '[:lower:]' '[:upper:]')"
    sub_u="$(printf '%s' "$subcmd" | tr '[:lower:]' '[:upper:]')"
    varname="${cmd_u}_${sub_u}_FLAGS"

    # Pull array by name robustly
    local -a flags=()
    if eval "[[ \${#${varname}[@]} -gt 0 ]]"; then
      eval "flags=(\"\${${varname}[@]}\")"
    fi

    # Build option lists and maps
    local -a opts=()
    declare -A long_to_short=()
    declare -A short_to_long=()

    local entry name short rest
    for entry in "${flags[@]}"; do
      # entry format: "name,short,Description,range,default"
      IFS=',' read -r name short rest <<< "$entry"
      if [[ -n "$name" ]]; then
        opts+=("--$name")
      fi
      if [[ -n "$short" ]]; then
        opts+=("-$short")
      fi
      # mappings for exclusion later
      if [[ -n "$name" && -n "$short" ]]; then
        long_to_short["$name"]="$short"
        short_to_long["$short"]="$name"
      fi
    done

    # Collect flags already present in the command line (words[1]..words[cword-1])
    declare -A used=()
    local i w key stripped other_used=false help_used=false
    for (( i=1; i < cword; i++ )); do
      w="${words[i]}"
      # long form --foo or --foo=bar
      if [[ "$w" == --* ]]; then
        # strip leading -- and any =value
        stripped="${w#--}"
        key="${stripped%%=*}"
        used["--$key"]=1
        # if we know a short alias, mark it used too
        if [[ -n "${long_to_short[$key]:-}" ]]; then
          used["-${long_to_short[$key]}"]=1
        fi
        # mark that a non-help flag has been used
        if [[ "$key" != "help" ]]; then
          other_used=true
        else
          help_used=true
        fi
      elif [[ "$w" == -? ]]; then
        # short form -x
        key="${w#-}"
        used["-$key"]=1
        # if we know long alias, mark long used too
        if [[ -n "${short_to_long[$key]:-}" ]]; then
          used["--${short_to_long[$key]}"]=1
          if [[ "${short_to_long[$key]}" != "help" ]]; then
            other_used=true
          else
            help_used=true
          fi
        else
          # plain short (not mapped), treat it as "other used" unless it's -h
          if [[ "$key" != "h" ]]; then
            other_used=true
          else
            help_used=true
          fi
        fi
      fi
      # Note: combined shorts (e.g. -ab) are not specially parsed here.
    done

    # If help was used, do not offer any other flags (and don't re-offer help)
    # Repository selectors are mutually exclusive.
    if [[ "$cmd" == gh && ( -n "${used[--playbooks]:-}" || -n "${used[--workflows]:-}" ) ]]; then
      used[--playbooks]=1
      used[-p]=1
      used[--workflows]=1
      used[-w]=1
    fi

    if [[ "$help_used" = true ]]; then
      COMPREPLY=()
      return 0
    fi

    # Only include --help/-h if no other flags are present so far
    if [[ "$other_used" = false ]]; then
      opts+=(--help -h)
    fi

    # Filter out used options
    local -a filtered=()
    local o
    for o in "${opts[@]}"; do
      [[ -n "${used[$o]:-}" ]] && continue
      filtered+=("$o")
    done

    # remove duplicates (stable)
    local -A seen=()
    local -a uniq_opts=()
    for o in "${filtered[@]}"; do
      [[ -n "$o" && -z "${seen[$o]:-}" ]] || continue
      uniq_opts+=("$o")
      seen["$o"]=1
    done

    COMPREPLY=( $(compgen -W "${uniq_opts[*]}" -- "$cur") )
    return 0
  fi

  return 0
}

# ------------------------------------------------------------
# Minimal fallback if bash-completion is not loaded
# ------------------------------------------------------------
if ! declare -F _init_completion >/dev/null 2>&1; then
  _init_completion() {
    COMPREPLY=()
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"
    words=("${COMP_WORDS[@]}")
    cword="$COMP_CWORD"
    return 0
  }
fi

# ------------------------------------------------------------
# Register completion
# ------------------------------------------------------------
complete -F _odev_completions odev
