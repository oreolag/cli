#!/usr/bin/env python3
"""Validate a machine's Slurm CMDB assignment without modifying any files."""

import argparse
import ipaddress
import json
import os
from pathlib import Path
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


def validate_assignment(server_file, controllers_file):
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

    catalogue = load_cmdb(controllers_file)
    controllers = catalogue.get("controllers")
    if not isinstance(controllers, list) or any(
        not isinstance(entry, dict) or not isinstance(entry.get("name"), str)
        or not entry["name"].strip() for entry in controllers
    ):
        raise SlurmConfigError("invalid_cmdb", "%s: controllers must be a list of named entries" % controllers_file)
    matches = [entry for entry in controllers if entry["name"] == controller]
    if len(matches) != 1:
        raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' must be defined exactly once" % (controllers_file, controller))
    address = matches[0].get("ip")
    try:
        if not isinstance(address, str):
            raise ValueError
        ipaddress.ip_address(address)
    except ValueError:
        raise SlurmConfigError("invalid_cmdb", "%s: controller '%s' needs a valid IP address" % (controllers_file, controller)) from None
    return {"controller": controller, "ip": address}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    default_server = os.environ.get("CMDB_DB_FILE") or "/opt/%s.yml" % socket.gethostname().split(".")[0]
    parser.add_argument("--db", type=Path, default=Path(default_server))
    parser.add_argument("--controllers", type=Path, default=Path("/opt/slurm.yml"))
    args = parser.parse_args(argv)
    try:
        result = validate_assignment(args.db, args.controllers)
    except SlurmConfigError as error:
        print_message(error.key, *error.values, error=True)
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
