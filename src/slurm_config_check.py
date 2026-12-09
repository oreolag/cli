#!/usr/bin/env python3
"""Validate a machine's Slurm CMDB assignment without modifying any files."""

import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import sys

from odev_messages import print_message

try:
    import yaml
except ImportError:
    print_message("missing_tool", "PyYAML", error=True)
    raise SystemExit(1)


class SlurmConfigError(ValueError):
    def __init__(self, key, *values):
        self.key = key
        self.values = values
        super().__init__(key, *values)


def load_cmdb(path):
    path = Path(path)
    try:
        with path.open(encoding="utf-8") as source:
            data = yaml.safe_load(source)
    except FileNotFoundError:
        raise SlurmConfigError("file_not_found", path) from None
    except PermissionError:
        raise SlurmConfigError("permission_denied", path) from None
    except (OSError, UnicodeError, yaml.YAMLError):
        raise SlurmConfigError("invalid_cmdb", path) from None
    if not isinstance(data, dict):
        raise SlurmConfigError("invalid_cmdb", "%s (expected a mapping)" % path)
    return data


def valid_short_name(value):
    return isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", value) is not None


def load_controllers(path):
    controllers = load_cmdb(path).get("controllers")
    if not isinstance(controllers, list):
        raise SlurmConfigError("invalid_cmdb", "%s: controllers must be a list" % path)
    names, clusters, assigned_workers = set(), set(), set()
    for entry in controllers:
        if not isinstance(entry, dict) or not valid_short_name(entry.get("name")):
            raise SlurmConfigError("invalid_cmdb", "%s: each controller needs a short hostname" % path)
        name = entry["name"]
        if name in names:
            raise SlurmConfigError("invalid_cmdb", "%s: duplicate controller '%s'" % (path, name))
        names.add(name)
        cluster = entry.get("cluster_name")
        if not valid_short_name(cluster) or cluster in clusters:
            raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' needs a valid, unique cluster_name" % (path, name))
        clusters.add(cluster)
        address = entry.get("ip")
        try:
            if not isinstance(address, str):
                raise ValueError
            ipaddress.ip_address(address)
        except ValueError:
            raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' needs a valid IP address" % (path, name)) from None
        workers = entry.get("workers")
        if not isinstance(workers, list) or any(not valid_short_name(worker) for worker in workers):
            raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' needs a workers list of short hostnames" % (path, name))
        for worker in workers:
            if worker in assigned_workers:
                raise SlurmConfigError("invalid_cmdb", "%s: duplicate worker assignment '%s'" % (path, worker))
            assigned_workers.add(worker)
    return controllers


def validate_assignment(server_file, controllers_file, hostname=None):
    """Return the assigned controller and IP, or raise a centralized-message error."""
    server = load_cmdb(server_file)
    assignment = server.get("slurm", {})
    if not isinstance(assignment, dict):
        raise SlurmConfigError("invalid_cmdb", "%s: slurm must be a mapping" % server_file)
    controller = assignment.get("controller")
    if controller is None or (isinstance(controller, str) and not controller.strip()):
        raise SlurmConfigError("missing_value", "slurm.controller in %s" % server_file)
    if not isinstance(controller, str):
        raise SlurmConfigError("invalid_cmdb", "%s: slurm.controller must be a single name" % server_file)
    controller = controller.strip()

    controllers = load_controllers(controllers_file)
    matches = [entry for entry in controllers if entry["name"] == controller]
    if len(matches) != 1:
        raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' must be defined exactly once" % (controllers_file, controller))
    worker = (hostname if hostname is not None else socket.gethostname()).split(".")[0]
    if worker not in matches[0]["workers"]:
        raise SlurmConfigError("invalid_cmdb", "%s: worker '%s' is not listed under assigned controller '%s'" % (controllers_file, worker, controller))
    return {"controller": controller, "ip": matches[0]["ip"]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    default_server = os.environ.get("CMDB_DB_FILE") or "/opt/%s.yml" % socket.gethostname().split(".")[0]
    parser.add_argument("--db", type=Path, default=Path(default_server))
    parser.add_argument("--controllers", type=Path, default=Path("/opt/slurm.yml"))
    parser.add_argument("--hostname", help="Machine hostname (default: local hostname)")
    args = parser.parse_args(argv)
    try:
        result = validate_assignment(args.db, args.controllers, args.hostname)
    except SlurmConfigError as error:
        print_message(error.key, *error.values, error=True)
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
