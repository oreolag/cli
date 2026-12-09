#!/usr/bin/env bash

# get script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# derive from SCRIPT_DIR
ODEV_PATH="${ODEV_PATH:-"$(dirname "$SCRIPT_DIR")"}"
WORKFLOWS_PATH="$SCRIPT_DIR/../submodules/workflows"

# constants
WORKFLOWS_REPOSITORY="$(eval echo "$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github workflows_repo)")"
PLAYBOOKS_USER_PATH="$(python3 "$ODEV_PATH/src/odev_path.py" playbooks)" || return 1
WORKFLOWS_PUSH_BRANCH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github push_branch_workflows)"
WORKFLOWS_REPO="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github workflows_repo)"
PLAYBOOKS_PUSH_BRANCH="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github push_branch_playbooks)"
PLAYBOOKS_REPO="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" github playbooks_repo)"
WORKFLOWS_USER_PATH="$(python3 "$ODEV_PATH/src/odev_path.py" workflows)" || return 1
INVENTORY_PATH="$(eval echo "$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" paths inventory)")"



# format
bold=$(tput bold)
italic=$(tput sitm 2>/dev/null || true)
normal=$(tput sgr0)

# reserve (action scripts currently echo parameters only)
RESERVE_DESCRIPTION="Show server availability and reservations" # (timezone: ${bold:-}$BOOKING_TIMEZONE${normal:-})
# Metadata readers set KEY; unrelated commands do not need booking defaults.
if [[ "${KEY:-RESERVE}" == RESERVE* ]]; then
  if [[ -z "${BOOKING_TIMEZONE:-}" ]]; then
    BOOKING_TIMEZONE="$(bash "$ODEV_PATH/src/booking_timezone.sh" "$ODEV_PATH" 2>/dev/null)" || BOOKING_TIMEZONE="UTC"
  fi
  RESERVE_FLAGS=()
  # add
  RESERVE_ADD_DESCRIPTION="Reserve a server for a specific time" #(timezone: ${bold:-}$BOOKING_TIMEZONE${normal:-})
  RESERVE_ADD_FLAGS=(
    "date,d,Booking date (YYYY-MM-DD or today/tomorrow),-,$(TZ="$BOOKING_TIMEZONE" date +%F)"
    "duration,,Duration (e.g. 5m or 1h),-,1h"
    "server,s,Server inventory name,-,-"
    "shared,,Users to share the booking with (comma-separated),-,-"
    "start,,Start time (HH:MM or now),HH:MM or now,now"
  )
  RESERVE_ADD_FLAGS_MANDATORY="server,start"
  # cancel
  RESERVE_CANCEL_DESCRIPTION="Cancel an active or future booking"
  RESERVE_CANCEL_FLAGS=(
    "reservation,r,Reservation ID to cancel,-,-"
  )
  RESERVE_CANCEL_FLAGS_MANDATORY="reservation"
  # list
  RESERVE_LIST_DESCRIPTION="Show server availability and reservations"
  RESERVE_LIST_FLAGS=(
    "date,d,Show reservations for YYYY-MM-DD or today/yesterday/tomorrow,-,-"
  )
  RESERVE_LIST_FLAGS_MANDATORY=""
  # share
  RESERVE_SHARE_DESCRIPTION="Share your booking with other users"
  RESERVE_SHARE_FLAGS=(
    "add,a,User to add to the booking,-,-"
    "reservation,r,Reservation ID to share,-,-"
    "remove,,User to remove from the booking,-,-"
  )
  RESERVE_SHARE_FLAGS_MANDATORY="reservation"
fi

# build
BUILD_DESCRIPTION="Project build using the workflow recipe"
BUILD_FLAGS=(
)

# delete
DELETE_DESCRIPTION="Deletes an artifact of your choice"
DELETE_FLAGS=(
)
# workflow
DELETE_WORKFLOW_DESCRIPTION="Deletes an existing user workflow"
DELETE_WORKFLOW_FLAGS=(
  "name,n,Workflow name,-,-"
)
DELETE_WORKFLOW_FLAGS_MANDATORY="name"
# playbook
DELETE_PLAYBOOK_DESCRIPTION="Deletes an existing user playbook"
DELETE_PLAYBOOK_FLAGS=(
  "name,n,Playbook name,-,-"
)
DELETE_PLAYBOOK_FLAGS_MANDATORY="name"

# examine 
EXAMINE_DESCRIPTION="System and device inspection"
EXAMINE_FLAGS=(
  "server,s,CMDB server name,-,-"
)

# get 
GET_DESCRIPTION="System and device information retrieval"
GET_FLAGS=(
)
# ip
GET_IP_DESCRIPTION="Get the IP address of a device according to ${bold}odev examine${normal}"
GET_IP_FLAGS=(
  "accel,a,Accelerator index,-,-"
  "endata,e,Data NIC index,-,-"
  "numa,n,Non-Uniform Memory Access (NUMA) index,-,0"
  "port,p,Port index,-,0"
)
GET_IP_FLAGS_MANDATORY="endata"
# mac
GET_MAC_DESCRIPTION="Get the MAC address of a device according to ${bold}odev examine${normal}"
GET_MAC_FLAGS=(
  "accel,a,Accelerator index,-,-"
  "endata,e,Data NIC index,-,-"
  "numa,n,Non-Uniform Memory Access (NUMA) index,-,0"
  "port,p,Port index,-,0"
)
GET_MAC_FLAGS_MANDATORY="endata"
# hosts
GET_HOSTS_DESCRIPTION="Show the Ansible inventory for your booked servers"
GET_HOSTS_FLAGS=(
)
GET_HOSTS_FLAGS_MANDATORY=""

# os
GET_OS_DESCRIPTION="Show operating system information"
GET_OS_FLAGS=(
)
GET_OS_FLAGS_MANDATORY=""

# tools
GET_TOOLS_DESCRIPTION="Show installed tools"
GET_TOOLS_FLAGS=(
)
GET_TOOLS_FLAGS_MANDATORY=""

# status
GET_STATUS_DESCRIPTION="Show service connection and authentication status"
GET_STATUS_FLAGS=(
  "ansible,a,Show Ansible version and configuration,-,-"
  "gh,g,Show GitHub authentication status,-,-"
  "slurm,s,Show Slurm controller node and job status,-,-"
  "tailscale,t,Show Tailscale connection status,-,-"
)
GET_STATUS_FLAGS_MANDATORY=""

# reserved
GET_RESERVED_DESCRIPTION="Show the servers you can use now"
GET_RESERVED_FLAGS=()

# ifconfig 
IFCONFIG_DESCRIPTION="Data-plane network interface configuration"
IFCONFIG_FLAGS=(
)

# create
CREATE_DESCRIPTION="Create a new playbook, project or workflow"
CREATE_FLAGS=(
)
# slurm
CREATE_SLURM_DESCRIPTION="Create a Slurm project for distributed computing"
CREATE_SLURM_FLAGS=(
  "name,n,Project name,-,-"
  "push,p,Push to GitHub,0|1,1"
)
CREATE_SLURM_FLAGS_MANDATORY="name,push"
# config
CREATE_CONFIG_DESCRIPTION="Create an experiment configuration inside an existing project"
CREATE_CONFIG_FLAGS=(
  "workflow,w,Workflow name,-,-"
  "project,p,Project name,-,-"
)
CREATE_CONFIG_FLAGS_MANDATORY="workflow,project"
# playbook
CREATE_PLAYBOOK_DESCRIPTION="Adds a new playbook to ${bold}$PLAYBOOKS_USER_PATH${normal}"
CREATE_PLAYBOOK_FLAGS=(
  "name,n,Playbook name,-,-"
)
CREATE_PLAYBOOK_FLAGS_MANDATORY="name"
# workflow
CREATE_WORKFLOW_DESCRIPTION="Creates a new accelerated workflow in ${bold}$WORKFLOWS_USER_PATH${normal}"
CREATE_WORKFLOW_FLAGS=(
  #"fork,f,Create GitHub fork of oreolag/workflows,-,-"
  "name,n,Workflow name,-,-"
  "template,t,Use existing workflow as template,-,-"
)
CREATE_WORKFLOW_FLAGS_MANDATORY="name"

# program
PROGRAM_DESCRIPTION="Device programming"
PROGRAM_FLAGS=(
)

# run
RUN_DESCRIPTION="Accelerated application execution"
RUN_FLAGS=(
)
# playbook
RUN_PLAYBOOK_DESCRIPTION="Runs a playbook on the selected hosts"
RUN_PLAYBOOK_FLAGS=(
  "name,n,Playbook name,-,-"
  "hosts,,Target host or group from ${bold}$INVENTORY_PATH/hosts_$USER${normal},-,local"
  "vars,v,Extra variables (example: \"force=true value=10\"),-,-"
)
RUN_PLAYBOOK_FLAGS_MANDATORY="name"

# set
SET_DESCRIPTION="Devices and host configuration"
SET_FLAGS=(
)
# mtu
SET_MTU_DESCRIPTION="Set the Maximum Transmission Unit (MTU) for a data network interface"
if [[ "${KEY:-SET_MTU}" == SET_MTU ]]; then
  mtu_min="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" constants mtu_min)"
  mtu_max="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" constants mtu_max)"
  mtu_default="$("$ODEV_PATH/src/read_yml.py" --db "$ODEV_PATH/vars.yml" constants mtu_default)"
fi
SET_MTU_FLAGS=(
  "hosts,,Target host or group from ${bold}$INVENTORY_PATH/hosts_$USER${normal},-,local"
  "endata,e,Data NIC index according to ${bold}odev examine${normal},-,-"
  "numa,n,Non-Uniform Memory Access (NUMA) index,-,0"
  "port,p,Port index,-,0"
  "value,v,MTU value,${mtu_min:-1500}-${mtu_max:-9000},${mtu_default:-1500}"
)
SET_MTU_FLAGS_MANDATORY="endata,value"

# update
UPDATE_DESCRIPTION="Update odev to the latest release/main version"
UPDATE_FLAGS=(
  "main,m,Use main branch instead of release,-,-"
)

# validate
VALIDATE_DESCRIPTION="Infrastructure functionality assessment"
VALIDATE_FLAGS=(
)
# nccl
#VALIDATE_NCCL_DESCRIPTION="NVIDIA Collective Communications Library (NCCL) validation"
#VALIDATE_NCCL_FLAGS=(
#  "ngpus,g,Number of GPUs,1-8,1"
#  "nthreads,t,Threads per process,1-64,1"
#  "minbytes,b,Minimum message size,1B|4K|8M|1G,8M"
#  "maxbytes,e,Maximum message size,1B|4K|1G|16G,1G"
#  "iters,n,Timed iterations,1-1000,20"
#  "datatype,d,Specify which datatype to use,int8|half|bfloat16|float,float"
#  "stepfactor,f,Multiplication factor between sizes,2|4|8,2"
#)
#VALIDATE_NCCL_FLAGS_MANDATORY="ngpus,minbytes,maxbytes"

# GitHub
GH_DESCRIPTION="GitHub support for workflows and playbooks"
GH_FLAGS=(
)
# status
GH_STATUS_DESCRIPTION="Fetches origin and shows Git status for the selected repository"
GH_STATUS_FLAGS=(
  "playbooks,p,Select the playbooks repository,-,-"
  "workflows,w,Select the workflows repository,-,-"
)
GH_STATUS_FLAGS_MANDATORY=""
# push
GH_PUSH_DESCRIPTION="Pushes the selected repository's current branch to your GitHub fork"
GH_PUSH_FLAGS=(
  "playbooks,p,Select the playbooks repository,-,-"
  "workflows,w,Select the workflows repository,-,-"
)
GH_PUSH_FLAGS_MANDATORY=""
# pull
GH_PULL_DESCRIPTION="Fetches and merges community main and fork branches locally"
GH_PULL_FLAGS=(
  "playbooks,p,Select the playbooks repository,-,-"
  "workflows,w,Select the workflows repository,-,-"
)
GH_PULL_FLAGS_MANDATORY=""
# pr
GH_PR_DESCRIPTION="Proposes the selected repository's current branch to the community repository"
GH_PR_FLAGS=(
  "playbooks,p,Select the playbooks repository,-,-"
  "workflows,w,Select the workflows repository,-,-"
)
GH_PR_FLAGS_MANDATORY=""
# diff
GH_DIFF_DESCRIPTION="Shows uncommitted changes in the selected repository"
GH_DIFF_FLAGS=(
  "playbooks,p,Select the playbooks repository,-,-"
  "workflows,w,Select the workflows repository,-,-"
)
GH_DIFF_FLAGS_MANDATORY=""

# workflows
workflows=()
for d in "$WORKFLOWS_PATH"/*/; do
  workflows+=("$(basename "$d")")
done

# source cmd_spec.sh for workflows
for wf in "${workflows[@]}"; do
  wf_i="$SCRIPT_DIR/../submodules/workflows/$wf/cmd_spec.sh"
  [[ -f "$wf_i" ]] && source "$wf_i"
done

# user workflows
workflows_user=()
if [[ -d "$WORKFLOWS_USER_PATH" ]]; then
  for d in "$WORKFLOWS_USER_PATH"/*; do
    [[ -d "$d" ]] || continue
    workflows_user+=("$(basename "$d")")
  done
fi

# source cmd_spec.sh for user workflows not in workflows
for wf in "${workflows_user[@]}"; do
  [[ " ${workflows[*]} " =~ " $wf " ]] && continue
  wf_i="$WORKFLOWS_USER_PATH/$wf/cmd_spec.sh"
  [[ -f "$wf_i" ]] && source "$wf_i"
done
