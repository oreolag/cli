"""Read-only Slurm eligibility checks and create-command failure gates."""
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import yaml

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'src'))
from slurm_config_check import SlurmConfigError, main, validate_assignment


class SlurmConfigTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='odev-slurm-check-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.server = self.root / 'worker.yml'
        self.catalogue = self.root / 'slurm.yml'
        self.write(self.server, {'slurm': {'controller': 'controller-01'}})
        self.write(self.catalogue, {'controllers': [self.controller_entry()]})

    def controller_entry(self, **changes):
        entry = {'name': 'controller-01', 'ip': '10.42.30.208',
                 'cluster_name': 'oreol-01', 'workers': ['worker']}
        entry.update(changes)
        return entry

    def write(self, path, data):
        path.write_text(yaml.safe_dump(data))

    def assert_rejected(self, key):
        with self.assertRaises(SlurmConfigError) as caught:
            validate_assignment(self.server, self.catalogue, hostname='worker')
        self.assertEqual(caught.exception.key, key)

    def test_valid_ipv4_and_ipv6(self):
        for address in ('10.42.30.208', '2001:db8::1'):
            self.write(self.catalogue, {'controllers': [self.controller_entry(ip=address)]})
            self.assertEqual(validate_assignment(self.server, self.catalogue, hostname='worker'),
                             {'controller': 'controller-01', 'ip': address})

    def test_independent_clusters_and_hostname_resolution(self):
        other = self.controller_entry(name='controller-02', ip='10.42.30.209',
                                      cluster_name='oreol-02', workers=['other'])
        self.write(self.catalogue, {'controllers': [self.controller_entry(), other]})
        with patch('slurm_config_check.socket.gethostname', return_value='worker.example.org'):
            self.assertEqual(validate_assignment(self.server, self.catalogue)['controller'], 'controller-01')
        with self.assertRaises(SlurmConfigError):
            validate_assignment(self.server, self.catalogue, hostname='other')
        self.write(self.server, {'slurm': {'controller': 'controller-02'}})
        self.assertEqual(validate_assignment(self.server, self.catalogue, hostname='other')['ip'], '10.42.30.209')

    def test_missing_invalid_and_duplicate_cluster_names(self):
        for name in (None, '', ' ', [], True, 'cluster with spaces'):
            self.write(self.catalogue, {'controllers': [self.controller_entry(cluster_name=name)]})
            self.assert_rejected('invalid_cmdb')
        entry = self.controller_entry()
        del entry['cluster_name']
        self.write(self.catalogue, {'controllers': [entry]})
        self.assert_rejected('invalid_cmdb')
        self.write(self.catalogue, {'controllers': [self.controller_entry(),
            self.controller_entry(name='controller-02', workers=['other'])]})
        self.assert_rejected('invalid_cmdb')

    def test_invalid_worker_lists_and_unlisted_worker(self):
        for workers in (None, 'worker', {}, [None], [1], [''], [' worker'],
                        ['worker.example.org'], [], ['other']):
            with self.subTest(workers=workers):
                self.write(self.catalogue, {'controllers': [self.controller_entry(workers=workers)]})
                self.assert_rejected('invalid_cmdb')
        entry = self.controller_entry()
        del entry['workers']
        self.write(self.catalogue, {'controllers': [entry]})
        self.assert_rejected('invalid_cmdb')

    def test_duplicate_workers_within_and_across_clusters(self):
        self.write(self.catalogue, {'controllers': [self.controller_entry(workers=['worker', 'worker'])]})
        self.assert_rejected('invalid_cmdb')
        self.write(self.catalogue, {'controllers': [self.controller_entry(),
            self.controller_entry(name='controller-02', cluster_name='oreol-02')]})
        self.assert_rejected('invalid_cmdb')

    def test_missing_and_empty_assignments(self):
        for value in ({}, {'slurm': {}}, {'slurm': {'controller': None}},
                      {'slurm': {'controller': ''}}, {'slurm': {'controller': '   '}}):
            with self.subTest(value=value):
                self.write(self.server, value)
                self.assert_rejected('missing_value')

    def test_invalid_assignment_types(self):
        for value in ([], {}, True, 12):
            self.write(self.server, {'slurm': {'controller': value}})
            self.assert_rejected('invalid_cmdb')
        for value in (None, [], 'controller-01'):
            self.write(self.server, {'slurm': value})
            self.assert_rejected('invalid_cmdb')

    def test_missing_files(self):
        self.server.unlink()
        self.assert_rejected('file_not_found')
        self.write(self.server, {'slurm': {'controller': 'controller-01'}})
        self.catalogue.unlink()
        self.assert_rejected('file_not_found')

    def test_invalid_yaml_and_document_types(self):
        for path in (self.server, self.catalogue):
            original = path.read_text()
            for content in ('controllers: [', '[]', '', 'null', 'a string'):
                with self.subTest(path=path, content=content):
                    path.write_text(content)
                    self.assert_rejected('invalid_cmdb')
            path.write_text(original)

    def test_unknown_and_duplicate_controllers(self):
        for entries in ([], [self.controller_entry(name='different')],
                        [self.controller_entry()] * 2):
            self.write(self.catalogue, {'controllers': entries})
            self.assert_rejected('invalid_cmdb')

    def test_invalid_catalogue_shape(self):
        for catalogue in ({}, {'controllers': {}}, {'controllers': [None]},
                          {'controllers': [{'ip': '10.0.0.1'}]}):
            self.write(self.catalogue, catalogue)
            self.assert_rejected('invalid_cmdb')

    def test_invalid_controller_addresses(self):
        for address in (None, '', 'bad-address', '256.0.0.1', 'controller.example.org', 1234, []):
            self.write(self.catalogue, {'controllers': [self.controller_entry(ip=address)]})
            self.assert_rejected('invalid_cmdb')

    def test_permission_error_uses_centralized_message(self):
        with patch('slurm_config_check.Path.open', side_effect=PermissionError):
            self.assert_rejected('permission_denied')

    def test_cli_success_and_failure_output(self):
        args = ['--db', str(self.server), '--controllers', str(self.catalogue), '--hostname', 'worker']
        output, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            self.assertEqual(main(args), 0)
        self.assertEqual(json.loads(output.getvalue())['controller'], 'controller-01')
        self.assertEqual(errors.getvalue(), '')
        self.write(self.server, {'slurm': {'controller': ''}})
        with contextlib.redirect_stderr(errors):
            self.assertEqual(main(args), 1)
        self.assertIn('Missing value: slurm.controller', errors.getvalue())

    def command_fixture(self):
        install = self.root / 'odev'
        source = install / 'src'
        source.mkdir(parents=True)
        commands = install / 'cmd/create'
        commands.mkdir(parents=True)
        command = commands / 'slurm.sh'
        command.write_bytes((ROOT / 'cmd/create/slurm.sh').read_bytes())
        for name in ('required_tools_print.sh', 'which.sh', 'odev_messages.py', 'slurm_config_check.py'):
            destination = source / name
            destination.write_bytes((ROOT / 'src' / name).read_bytes())
            destination.chmod(0o755)
        (source / 'required_tools').write_text('sbatch\nsrun\n')
        for name in ('read_yml.py', 'odev_path.py'):
            (source / name).write_text('#!/usr/bin/env python3\nimport os\nprint(os.environ["TEST_CMDB"] if "read_yml" in __file__ else os.environ["TEST_PROJECTS"])\n')
            (source / name).chmod(0o755)
        # Stub metadata/path prompts to reach exactly the production preflight.
        for name, body in {
            'cmd_description_read.sh': 'echo Slurm',
            'cmd_flags_read.sh': ':', 'cmd_mandatory_flags_read.sh': ':',
            'cmd_help_print.sh': 'exit 2',
            'odev_path_check.sh': 'echo REACHED_PROJECT_PATH_CHECK; exit 42',
        }.items():
            (source / name).write_text('#!/bin/bash\n' + body + '\n')
            (source / name).chmod(0o755)
        binaries = self.root / 'bin'
        binaries.mkdir()
        python = binaries / 'python3'
        python.write_text('#!' + sys.executable + '\nimport os,sys\nos.execv(sys.executable, [sys.executable, *sys.argv[1:]])\n')
        python.chmod(0o755)
        for name in ('sbatch', 'srun'):
            (binaries / name).write_text('#!/bin/sh\nexit 0\n')
            (binaries / name).chmod(0o755)
        # Bash 3 on macOS lacks mapfile. Metadata is empty in this fixture, so
        # supply an empty-array stub for that builtin only when unavailable.
        startup = self.root / 'bash-env'
        startup.write_text('if ! type mapfile >/dev/null 2>&1; then mapfile() { eval "$2=()"; }; fi\n')
        environment = dict(os.environ, ODEV_PATH=str(install), CMDB_DB_FILE=str(self.server),
            HOSTNAME='worker', TEST_CMDB=str(self.root), TEST_PROJECTS=str(self.root / 'projects'),
            PATH=str(binaries) + os.pathsep + os.environ['PATH'], TERM='xterm',
            BASH_ENV=str(startup), PYTHONDONTWRITEBYTECODE='1')
        return command, binaries, environment

    def test_create_command_rejects_missing_tools_before_project_creation(self):
        command, binaries, environment = self.command_fixture()
        for tool in ('sbatch', 'srun'):
            path = binaries / tool
            path.rename(path.with_suffix('.disabled'))
            result = subprocess.run(['bash', str(command)], env=environment, capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn('Missing tool: ' + tool, result.stderr)
            self.assertNotIn('REACHED_PROJECT_PATH_CHECK', result.stdout)
            self.assertFalse((self.root / 'projects').exists())
            path.with_suffix('.disabled').rename(path)

    def test_create_command_rejects_assignment_before_project_creation(self):
        command, _, environment = self.command_fixture()
        self.write(self.server, {'slurm': {'controller': ''}})
        result = subprocess.run(['bash', str(command)], env=environment, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('Missing value: slurm.controller', result.stderr)
        self.assertFalse((self.root / 'projects').exists())

    def test_create_command_rejects_unlisted_worker_before_project_creation(self):
        command, _, environment = self.command_fixture()
        self.write(self.catalogue, {'controllers': [self.controller_entry(workers=['other'])]})
        result = subprocess.run(['bash', str(command)], env=environment, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("worker 'worker' is not listed", result.stderr)
        self.assertNotIn('REACHED_PROJECT_PATH_CHECK', result.stdout)
        self.assertFalse((self.root / 'projects').exists())

    def test_create_command_valid_configuration_reaches_next_check(self):
        command, _, environment = self.command_fixture()
        result = subprocess.run(['bash', str(command)], env=environment, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('REACHED_PROJECT_PATH_CHECK', result.stdout)
        self.assertFalse((self.root / 'projects').exists())


if __name__ == '__main__':
    unittest.main()
