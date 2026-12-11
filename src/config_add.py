#!/usr/bin/env python3
"""Prompt for settings from JSON definitions and create a numbered config."""

import argparse
import json
import math
from pathlib import Path
import re
import sys

import yaml


def validate(name, value, definition):
    kind = definition["type"]
    if kind == "integer":
        valid_type = type(value) is int
    elif kind == "number":
        valid_type = type(value) in (int, float)
    elif kind == "string":
        valid_type = isinstance(value, str)
    else:
        raise ValueError(f"Unsupported parameter type for {name}: {kind}")
    if not valid_type:
        raise ValueError(f"{name} must have type {kind}")
    if kind in ("integer", "number"):
        if not math.isfinite(value):
            raise ValueError(f"{name} must be finite")
        if "min" in definition and value < definition["min"]:
            raise ValueError(f"{name} must be at least {definition['min']}")
        if "max" in definition and value > definition["max"]:
            raise ValueError(f"{name} must be at most {definition['max']}")
    if "choices" in definition and value not in definition["choices"]:
        raise ValueError(f"{name} must be one of {definition['choices']}")
    return value


def parameter_definitions(definitions):
    """Read flat parameters or one level of named parameter sections."""
    fields = []
    for name, definition in definitions.items():
        if not isinstance(definition, dict) or not definition:
            raise ValueError(f"Invalid definition for {name}")
        if "type" in definition:
            fields.append((None, name, definition))
        else:
            for field, specification in definition.items():
                if not isinstance(specification, dict) or "type" not in specification:
                    raise ValueError(f"Invalid definition for {name}.{field}")
                fields.append((name, field, specification))
    return fields


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("definitions", type=Path, help="Parameter definitions; output goes to configs/ beside this file")
    args = parser.parse_args()
    try:
        with (Path(__file__).resolve().parents[1] / "vars.yml").open(encoding="utf-8") as stream:
            settings = yaml.safe_load(stream)
        index_width = settings.get("config_index_width", 3)
        if type(index_width) is not int or index_width < 1:
            raise ValueError("config_index_width must be a positive integer")
    except (OSError, ValueError, AttributeError, yaml.YAMLError) as error:
        parser.error(f"Cannot read configuration numbering settings: {error}")
    try:
        with args.definitions.open(encoding="utf-8") as stream:
            definitions = json.load(stream)
        if not isinstance(definitions, dict) or not definitions:
            raise ValueError("Parameter definitions must be a nonempty JSON object")
        converters = {"integer": int, "number": float, "string": str}
        fields = parameter_definitions(definitions)
        for section, name, definition in fields:
            label = f"{section}.{name}" if section is not None else name
            validate(label, definition["default"], definition)
    except (OSError, ValueError, KeyError, TypeError, OverflowError) as error:
        parser.error(f"Cannot read parameter definitions: {error}")

    config = {}
    try:
        for section, name, definition in fields:
            label = f"{section}.{name}" if section is not None else name
            prompt = label
            if "choices" in definition:
                prompt += " (" + "|".join(str(value) for value in definition["choices"]) + ")"
            elif "min" in definition and "max" in definition:
                prompt += f" ({definition['min']}-{definition['max']})"
            elif "min" in definition:
                prompt += f" (>={definition['min']})"
            elif "max" in definition:
                prompt += f" (<={definition['max']})"
            prompt += f" [{definition['default']}]: "
            while True:
                # Keep prompts visible when the caller captures the result path.
                print(prompt, end="", file=sys.stderr, flush=True)
                answer = input().strip()
                try:
                    value = (converters[definition["type"]](answer) if answer
                             else definition["default"])
                    value = validate(label, value, definition)
                    if section is None:
                        config[name] = value
                    else:
                        config.setdefault(section, {})[name] = value
                    break
                except (ValueError, TypeError, OverflowError):
                    # Repeat exactly the same prompt, without an error message.
                    continue
    except (EOFError, KeyboardInterrupt):
        print(file=sys.stderr)
        return 1

    # No output file is created until every answer is valid.
    content = json.dumps(config, indent=2, allow_nan=False) + "\n"

    output_dir = args.definitions.parent / "configs"
    try:
        output_dir.mkdir(exist_ok=True)
    except OSError as error:
        parser.error(f"Cannot create configuration directory: {error}")

    # Exclusive creation also prevents overwrites by concurrent invocations.
    # Preserve index identity if the configured width changes later.
    used_indices = set()
    for path in output_dir.glob("config_*.json"):
        match = re.fullmatch(r"config_([0-9]+)\.json", path.name)
        if match:
            used_indices.add(int(match[1]))
    number = 1
    while True:
        if number in used_indices:
            number += 1
            continue
        output = output_dir / f"config_{number:0{index_width}d}.json"
        try:
            with output.open("x", encoding="utf-8") as stream:
                stream.write(content)
            break
        except FileExistsError:
            number += 1
        except OSError as error:
            parser.error(f"Cannot create configuration: {error}")
    # Return the filename; the odev command owns its user-facing success message.
    print(output)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
