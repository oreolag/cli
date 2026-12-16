#!/usr/bin/env bash
set -euo pipefail

unit="${1:-GB}"
if [[ $# -gt 0 ]]; then shift; fi
numa_index=""
if [[ $# -gt 0 && "$1" != --* ]]; then
    numa_index="$1"
    shift
fi
storage_path=""
metric="available"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --path|--metric)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf 'Missing value for %s\n' "$1" >&2
                exit 1
            fi
            if [[ "$1" == "--path" ]]; then
                storage_path="$2"
            else
                metric="$2"
            fi
            shift 2
            ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; exit 1 ;;
    esac
done

case "$metric" in
    total|available) ;;
    *) printf 'Storage metric must be total or available.\n' >&2; exit 1 ;;
esac
if [[ "$metric" == "total" && -n "$storage_path" ]]; then
    printf '%s\n' '--path is only supported for available space.' >&2
    exit 1
fi

# Count installed disk capacity once per disk when total is requested.
# Count available space once per mounted local disk filesystem.
# An optional path selects its local filesystem, not the directory's size.
# Follow partitions/LVM back to their disks to determine NUMA locality.
total_bytes=$(python3 - "$numa_index" "$storage_path" "$metric" <<'PYTHON'
import json
import os
from pathlib import Path
import subprocess
import sys

requested_node = sys.argv[1]
storage_path = sys.argv[2]
metric = sys.argv[3]
requested_device = os.stat(storage_path).st_dev if storage_path else None
topology = json.loads(subprocess.check_output(
    ["lsblk", "--json", "--bytes", "--tree", "--output", "NAME,TYPE,MAJ:MIN,MOUNTPOINTS,SIZE"],
    text=True,
))["blockdevices"]
filesystems = {}
local_disks = {}

def visit(device, disks=()):
    if device["type"] == "disk":
        disks = (device["name"],)
        local_disks[device["maj:min"]] = device
    if disks:
        entry = filesystems.setdefault(device["maj:min"], {"mounts": [], "disks": set()})
        entry["disks"].update(disks)
        entry["mounts"].extend(m for m in device.get("mountpoints", []) if m and m != "[SWAP]")
    for child in device.get("children", []):
        visit(child, disks)

for device in topology:
    visit(device)

node_paths = list(Path("/sys/devices/system/node").glob("node[0-9]*"))

def disk_node(disk):
    path = (Path("/sys/class/block") / disk).resolve()
    # SATA disks may expose NUMA locality on their parent PCI controller.
    for parent in (path, *path.parents):
        node_file = parent / "numa_node"
        if node_file.is_file():
            node = int(node_file.read_text().strip())
            if node >= 0:
                return str(node)
    if len(node_paths) == 1:
        return node_paths[0].name[4:]
    raise RuntimeError(f"Cannot determine NUMA node for {disk}")

if metric == "total":
    print(sum(int(disk["size"]) for disk in local_disks.values()
              if not requested_node or disk_node(disk["name"]) == requested_node))
    sys.exit(0)

total = 0
matched = False
for entry in filesystems.values():
    if not entry["mounts"]:
        continue
    if requested_device is not None and os.stat(entry["mounts"][0]).st_dev != requested_device:
        continue
    if requested_node:
        nodes = {disk_node(disk) for disk in entry["disks"]}
        if len(nodes) != 1:
            raise RuntimeError("Filesystem spans multiple NUMA nodes")
        if requested_node not in nodes:
            continue
    stats = os.statvfs(entry["mounts"][0])
    total += max(0, stats.f_bavail) * stats.f_frsize
    matched = True
if storage_path and not matched:
    raise RuntimeError(f"Path is not on a matching mounted local disk filesystem: {storage_path}")
print(total)
PYTHON
)

# ---- single output block ----
if [[ "$unit" == "auto" ]]; then
    unit=$(awk -v b="$total_bytes" 'BEGIN {
        if (b >= 1024^4) print "TB";
        else if (b >= 1024^3) print "GB";
        else if (b >= 1024^2) print "MB";
        else if (b >= 1024) print "KB";
        else print "B";
    }')
fi

case "$unit" in
    B)  printf "%sB\n"  "$total_bytes" ;;
    KB) printf "%.0fKB\n" "$(awk -v b="$total_bytes" 'BEGIN{print b/1024}')" ;;
    MB) printf "%.0fMB\n" "$(awk -v b="$total_bytes" 'BEGIN{print b/1024/1024}')" ;;
    GB) printf "%.0fGB\n" "$(awk -v b="$total_bytes" 'BEGIN{print b/1024/1024/1024}')" ;;
    TB) printf "%.1fTB\n" "$(awk -v b="$total_bytes" 'BEGIN{print b/1024/1024/1024/1024}')" ;;
    *)  printf "%s\n" "$total_bytes" ;;
esac
