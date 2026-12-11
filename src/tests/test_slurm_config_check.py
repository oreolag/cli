"""Read-only Slurm eligibility and controller assignment checks."""
import contextlib
import io
import json
from pathlib import Path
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



if __name__ == '__main__':
    unittest.main()
