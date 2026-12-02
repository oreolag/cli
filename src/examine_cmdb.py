#!/usr/bin/env python3
"""Prepare CMDB-only rows for the shared examine NUMA table renderer."""
import sys
from pathlib import Path

from cmdb_get import load_yaml


def value(item):
    if item is None or item == "":
        return "-"
    return str(item).replace("\t", " ").replace("\n", " ")


def prepare(path, output):
    devices = load_yaml(path).get("devices", {})
    cpu = devices.get("cpu") or {}
    if isinstance(cpu, list):
        cpu = cpu[0] if cpu else {}
    summary = [("CPU model", "model"), ("CPU(s)", "count"),
               ("Total memory", "memory"), ("Total storage", "storage")]
    (output / "summary").write_text("".join(
        f"{label}\t{value(cpu.get(key))}\n" for label, key in summary))
    nodes = cpu.get("numa") or [dict(id=0, list=cpu.get("list"),
                                    memory=cpu.get("memory"), storage=cpu.get("storage"))]
    manifest = []
    for index, node in enumerate(nodes):
        node_id = int(node.get("id", index))
        counts = []
        for category in ("endata", "gpu", "accel"):
            entries = devices.get(category) or []
            if isinstance(entries, dict):
                entries = [entries]
            ids = node.get(category) or []
            if not cpu.get("numa"):
                ids = [entry.get("id", i) for i, entry in enumerate(entries)]
            rows = []
            for i, device in enumerate(entries):
                device_id = device.get("id", i)
                if device_id not in ids:
                    continue
                ports = device.get("uplinks") or device.get("access") or []
                if not ports:
                    ports = [None]
                for port_index, port in enumerate(ports):
                    address = port.get("ip_address") if port else None
                    mask = port.get("ip_mask") if port else None
                    if address and mask is not None:
                        address = f"{address}/{mask}"
                    rows.append([device_id, port.get("id", port_index) if port else None,
                                 device.get("model"), device.get("serial") or device.get("uuid"),
                                 (port.get("bdf") if port else None) or device.get("bdf"),
                                 address, port.get("mac") if port else None,
                                 port.get("name") if port else None])
            (output / f"examine_{category}_{node_id}").write_text("".join(
                "\t".join(value(cell) for cell in row) + "\n" for row in rows))
            counts.append(len(rows))
        manifest.append([node_id, node.get("list"), node.get("memory"), node.get("storage"), *counts])
    (output / "numa").write_text("".join(
        "\t".join(value(cell) for cell in row) + "\n" for row in manifest))


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
