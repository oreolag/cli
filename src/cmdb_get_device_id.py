#!/usr/bin/env python3
"""Resolve a NUMA-local device index to its global CMDB ID."""

import argparse
import sys

from cmdb_get import find_by_id, load_yaml, resolve_db_path
from odev_messages import print_message


def get_device_id(data, numa, device_type, index):
    devices = data.get("devices") or {}
    cpu = devices.get("cpu") or {}
    if isinstance(cpu, list):
        cpu = cpu[0] if cpu else {}
    node = find_by_id(cpu.get("numa"), numa)
    if node is None:
        raise ValueError("invalid_numa", numa)
    ids = node.get(device_type) or []
    if index < 0 or not isinstance(ids, list) or index >= len(ids):
        raise ValueError("invalid_typed_device_index", device_type, index)
    device_id = ids[index]
    entries = devices.get(device_type) or []
    if isinstance(entries, dict):
        entries = [entries]
    if not isinstance(device_id, int) or find_by_id(entries, device_id) is None:
        raise ValueError("invalid_device", device_id)
    return device_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", help="CMDB file (default: same as cmdb_get.py)")
    parser.add_argument("--numa", type=int, default=0, help="NUMA ID (default: 0)")
    parser.add_argument("--type", required=True, choices=("enoob", "enmgmt", "endata", "gpu", "accel"))
    parser.add_argument("--index", required=True, type=int, help="Device position within the NUMA list")
    args = parser.parse_args()
    try:
        device_id = get_device_id(load_yaml(resolve_db_path(args.db)), args.numa, args.type, args.index)
    except ValueError as error:
        print_message(error.args[0], *error.args[1:], error=True)
        return 1
    print(device_id)
    return 0


if __name__ == "__main__":
    sys.exit(main())
