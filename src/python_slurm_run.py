#!/usr/bin/env python3
"""Launch the prepared Python project through Slurm; local runs bypass this helper."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import socket
import sys

from odev_messages import print_message
from slurm_config_check import SlurmConfigError, validate_assignment


def invalid(name, value, expected):
    raise SlurmConfigError('invalid_value', name, value, expected)


def slurm_options(settings):
    if not isinstance(settings, dict):
        invalid('slurm', settings, 'a Slurm settings object')
    options = []
    for field, flag in [('partition', 'partition'), ('nodes', 'nodes'), ('ntasks', 'ntasks'),
                        ('cpus_per_task', 'cpus-per-task'), ('time', 'time')]:
        if field not in settings:
            raise SlurmConfigError('missing_value', 'slurm.' + field)
        value = settings[field]
        if field in ('nodes', 'ntasks', 'cpus_per_task'):
            if type(value) is not int or value < 1:
                invalid('slurm.' + field, value, 'positive integer')
        elif field == 'partition':
            if not isinstance(value, str) or not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*', value):
                invalid('slurm.partition', value, 'one partition name')
        elif not isinstance(value, str) or not re.fullmatch(r'(?:\d+-)?\d+(?::\d{1,2}){0,2}', value):
            invalid('slurm.time', value, 'Slurm time such as 00:02:00')
        options.append('--%s=%s' % (flag, value))
    return options


def launch(args):
    """Return command and environment so resource selection can be tested safely."""
    mode = args.mode
    if mode not in ('srun', 'sbatch'):
        invalid('--slurm', mode, 'srun or sbatch')
    for tool in (['srun', 'sbatch'] if mode == 'sbatch' else ['srun']):
        if shutil.which(tool) is None:
            raise SlurmConfigError('missing_tool', tool)
    backend = Path('BACKEND_NAME')
    if not backend.is_file() or backend.read_text().strip() != 'slurm':
        raise SlurmConfigError('missing_prerequisite', 'a Python project created with --backend slurm')
    validate_assignment(args.db, args.controllers, args.hostname)
    settings = json.loads(args.config.read_text()).get('slurm')
    if settings is None:
        raise SlurmConfigError('missing_value', 'slurm in %s' % args.config)
    options = slurm_options(settings)
    threads = settings['cpus_per_task']
    environment = os.environ.copy()
    for name in ('OMP_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'MKL_NUM_THREADS',
                 'BLIS_NUM_THREADS', 'NUMEXPR_NUM_THREADS'):
        environment[name] = str(threads)
    if mode == 'sbatch':
        if not Path('main.sbatch').is_file():
            raise SlurmConfigError('file_not_found', 'main.sbatch')
        logs = Path.cwd() / 'logs'
        logs.mkdir(exist_ok=True)
        command = ['sbatch', *options, '--chdir=' + str(Path.cwd()), '--export=ALL',
                   '--output=' + str(logs / 'slurm-%j.out'),
                   '--error=' + str(logs / 'slurm-%j.err'),
                   'main.sbatch', str(args.config)]
    else:
        command = ['srun', *options, str(Path.cwd() / '.venv/bin/python'),
                   str(Path.cwd() / 'main.py'), '--config', str(args.config.resolve())]
    return command, environment


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', required=True, type=Path)
    parser.add_argument('--mode', default='-')
    parser.add_argument('--db', required=True, type=Path)
    parser.add_argument('--controllers', required=True, type=Path)
    parser.add_argument('--hostname', default=socket.gethostname().split('.')[0])
    args = parser.parse_args()
    try:
        command, environment = launch(args)
        os.execvpe(command[0], command, environment)
    except SlurmConfigError as error:
        print_message(error.key, *error.values, error=True)
    except FileNotFoundError as error:
        print_message('file_not_found', error.filename, error=True)
    except PermissionError as error:
        print_message('permission_denied', error.filename, error=True)
    except (OSError, ValueError, AttributeError, TypeError) as error:
        print_message('invalid_value', 'Slurm execution', str(error), 'valid Slurm configuration', error=True)
    return 1


if __name__ == '__main__':
    sys.exit(main())
