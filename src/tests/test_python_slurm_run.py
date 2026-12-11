"""Slurm launch planning and command execution without a scheduler or real services."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'src'))
# The source override lets the same tests exercise staged changes before applying.
SOURCE = Path(os.environ.get('ODEV_SLURM_TEST_SOURCE', ROOT / 'src/python_slurm_run.py'))
spec = importlib.util.spec_from_file_location('python_slurm_run', SOURCE)
slurm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(slurm)


class PythonSlurmRunTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.old_cwd = Path.cwd()
        os.chdir(self.root)
        self.addCleanup(os.chdir, self.old_cwd)
        (self.root / 'BACKEND_NAME').write_text('slurm\n')
        (self.root / 'main.sbatch').touch()
        (self.root / 'main.py').touch()
        self.settings = dict(partition='debug', nodes=1, ntasks=1, cpus_per_task=2, time='00:02:00')
        (self.root / 'configs').mkdir()
        self.config = self.root / 'configs/config_001.json'
        self.write_config()
        self.server = self.root / 'worker.yml'
        self.server.write_text('slurm:\n  controller: controller\ndevices:\n  cpu:\n    numa:\n      - id: 1\n        list: "2-3"\n')
        self.controllers = self.root / 'slurm.yml'
        self.controllers.write_text('controllers:\n  - name: controller\n    ip: 10.0.0.1\n    cluster_name: test\n    workers: [worker]\n')
        self.args = argparse.Namespace(config=self.config, mode='srun', db=self.server,
                                       controllers=self.controllers, hostname='worker')
        self.hostname = patch.object(slurm.socket, 'gethostname', return_value='worker')
        self.hostname.start()
        self.addCleanup(self.hostname.stop)
        self.tools = patch.object(slurm.shutil, 'which', return_value='/fake/tool')
        self.tools.start()
        self.addCleanup(self.tools.stop)

    def write_config(self):
        self.config.write_text(json.dumps({'slurm': self.settings, 'matrix_size': 3}))

    def test_srun_resources_and_thread_environment(self):
        command, environment = slurm.launch(self.args)
        self.assertEqual(command[0], 'srun')
        self.assertIn('--cpus-per-task=2', command)
        self.assertIn('--partition=debug', command)
        self.assertEqual(command[-2:], ['--config', str(self.config.resolve())])
        self.assertEqual(environment['OPENBLAS_NUM_THREADS'], '2')
        self.assertNotIn('--nodelist=worker', command)
        self.assertFalse((self.root / 'logs').exists())

    def test_sbatch_forwards_selected_config_and_options(self):
        self.args.mode = 'sbatch'
        command, _ = slurm.launch(self.args)
        self.assertEqual(command[0], 'sbatch')
        self.assertIn('--ntasks=1', command)
        self.assertIn('--export=ALL', command)
        self.assertEqual(command[-2:], ['main.sbatch', str(self.config)])
        self.assertTrue((self.root / 'logs').is_dir())
        self.assertIn('--output=' + str(Path.cwd() / 'logs/slurm-%j.out'), command)
        self.assertIn('--error=' + str(Path.cwd() / 'logs/slurm-%j.err'), command)

    def test_existing_logs_are_preserved_on_repeated_submission(self):
        self.args.mode = 'sbatch'
        slurm.launch(self.args)
        existing = self.root / 'logs/slurm-1.out'
        existing.write_text('previous output')
        slurm.launch(self.args)
        self.assertEqual(existing.read_text(), 'previous output')

    def test_logs_path_must_be_a_directory(self):
        self.args.mode = 'sbatch'
        (self.root / 'logs').write_text('not a directory')
        with self.assertRaises(FileExistsError):
            slurm.launch(self.args)

    def test_relative_config_path_is_forwarded_for_both_slurm_modes(self):
        self.args.config = Path('configs/config_001.json')
        for mode in ('srun', 'sbatch'):
            self.args.mode = mode
            command, _ = slurm.launch(self.args)
            expected = str(self.args.config.resolve()) if mode == 'srun' else str(self.args.config)
            self.assertEqual(command[-1], expected)

    def test_invalid_resource_values_fail_before_submission(self):
        for key, value in [('nodes', True), ('ntasks', 0), ('cpus_per_task', '2'),
                           ('time', '--bad'), ('partition', 'debug --bad')]:
            previous = self.settings[key]
            self.settings[key] = value
            self.write_config()
            with self.assertRaises(slurm.SlurmConfigError):
                slurm.launch(self.args)
            self.settings[key] = previous

    def test_missing_prerequisites_and_assignment(self):
        with patch.object(slurm.shutil, 'which', return_value=None):
            with self.assertRaises(slurm.SlurmConfigError) as error:
                slurm.launch(self.args)
            self.assertEqual(error.exception.key, 'missing_tool')
        (self.root / 'BACKEND_NAME').write_text('local')
        with self.assertRaises(slurm.SlurmConfigError):
            slurm.launch(self.args)
        (self.root / 'BACKEND_NAME').write_text('slurm')
        self.server.write_text('slurm:\n  controller: ""\n')
        with self.assertRaises(slurm.SlurmConfigError) as error:
            slurm.launch(self.args)
        self.assertEqual(error.exception.key, 'missing_value')

    def test_cli_executes_fake_sbatch_safely(self):
        binaries = self.root / 'bin'
        binaries.mkdir()
        for name in ['sbatch', 'srun']:
            tool = binaries / name
            tool.write_text('#!' + sys.executable + '\nimport json,os,sys\n'
                            'print(json.dumps({"args":sys.argv[1:],"threads":os.environ["OMP_NUM_THREADS"],"logs_exist":os.path.isdir("logs")}))\n')
            tool.chmod(0o755)
        result = subprocess.run([sys.executable, str(SOURCE), '--config', str(self.config),
                                 '--mode', 'sbatch', '--db', str(self.server),
                                 '--controllers', str(self.controllers), '--hostname', 'worker'],
                                env=dict(os.environ, PATH=str(binaries) + os.pathsep + os.environ['PATH'],
                                         PYTHONPATH=str(ROOT / 'src'), PYTHONDONTWRITEBYTECODE='1'),
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        self.assertIn('--cpus-per-task=2', output['args'])
        self.assertEqual(output['threads'], '2')
        self.assertTrue(output['logs_exist'])

    def test_completion_modes_and_cmdb_numa_indices(self):
        source = self.root / 'completion-fixture/src'
        source.mkdir(parents=True)
        reader = source / 'read_yml.py'
        reader.write_text('#!/bin/sh\necho /unused\n')
        reader.chmod(0o755)
        projects = self.root / 'projects'
        for name in ('new_one', 'new_two'):
            (projects / 'python' / name / 'configs').mkdir(parents=True)
        (projects / 'python/new_one/configs/config_1.json').touch()
        (projects / 'python/new_one/configs/config_002.json').touch()
        (projects / 'python/new_one/config_009.json').touch()
        (source / 'odev_path.py').write_text('print(' + repr(str(projects)) + ')\n')
        command = r'''source "$COMPLETION_SOURCE"
getent() { printf 'odev-users:x:1000:%s\n' "$USER"; }
_odev_source_flags() { return 0; }
for flag in --slurm -s; do
  COMP_WORDS=(odev run python "$flag" ""); COMP_CWORD=4
  _odev_completions
  [[ "${COMPREPLY[*]}" == "srun sbatch" ]] || exit 1
  COMP_WORDS=(odev run python "$flag" sb); COMP_CWORD=4
  _odev_completions
  [[ "${COMPREPLY[*]}" == sbatch ]] || exit 1
done
COMP_WORDS=(odev run python --numa ""); COMP_CWORD=4
_odev_completions
[[ "${COMPREPLY[*]}" == 1 ]] || exit 1
# Project completion must work even when unrelated metadata fails to load.
_odev_source_flags() { return 1; }
for action in build run delete; do
  for flag in --project -p; do
    COMP_WORDS=(odev "$action" python "$flag" ne); COMP_CWORD=4
    _odev_completions
    [[ "${COMPREPLY[*]}" == "new_one new_two" ]] || exit 1
  done
done
_odev_source_flags() { return 0; }
for flag in --project -p; do
  COMP_WORDS=(odev run python "$flag" new_one --config ""); COMP_CWORD=6
  _odev_completions
  [[ "${COMPREPLY[*]}" == "1 2" ]] || exit 1
done
'''
        binaries = self.root / 'python-bin'
        binaries.mkdir()
        python = binaries / 'python3'
        python.write_text('#!/bin/sh\nexec ' + sys.executable + ' \"$@\"\n')
        python.chmod(0o755)
        result = subprocess.run(['bash', '-c', command], text=True, capture_output=True,
            env=dict(os.environ, ODEV_PATH=str(source.parent), CMDB_DB_FILE=str(self.server),
                     PATH=str(binaries) + os.pathsep + os.environ['PATH'],
                     COMPLETION_SOURCE=str(ROOT / 'odev_completion.sh')))
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_workflow_without_execution_flags_remains_local(self):
        workflow = Path(os.environ.get('ODEV_WORKFLOW_TEST_SOURCE',
                            ROOT.parent / 'workflows/python/run.sh'))
        if not workflow.is_file():
            self.skipTest('Standalone Python workflow checkout not present')
        body = workflow.read_text().split("# run using the project's prepared Python environment", 1)[1]
        python = self.root / '.venv/bin/python'
        python.parent.mkdir(parents=True)
        python.write_text('#!' + sys.executable + '\nimport sys\nprint("LOCAL", *sys.argv[1:])\n')
        python.chmod(0o755)
        result = subprocess.run(['bash', '-c', body], capture_output=True, text=True,
            env=dict(os.environ, ODEV_PATH=str(ROOT), PROJECTS_PATH=str(self.root.parent),
                     SUBCOMMAND='', name=self.root.name, config='1', numa='-', slurm='-'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('LOCAL main.py --config configs/config_001.json', result.stdout)
        # A differently padded duplicate must fail rather than select arbitrarily.
        (self.root / 'configs/config_1.json').write_text('{}')
        result = subprocess.run(['bash', '-c', body], capture_output=True, text=True,
            env=dict(os.environ, ODEV_PATH=str(ROOT), PROJECTS_PATH=str(self.root.parent),
                     SUBCOMMAND='', name=self.root.name, config='1', numa='-', slurm='-'))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('one matching configuration file', result.stderr)
        self.assertNotIn('LOCAL', result.stdout)

    def test_create_completion_keeps_python_without_legacy_slurm_workflow(self):
        result = subprocess.run(['bash', '-c',
            'source "$ODEV_PATH/odev_completion.sh"; _odev_list_subcommands "$ODEV_PATH/cmd" create'],
            env=dict(os.environ, ODEV_PATH=str(ROOT)), text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('python', result.stdout.splitlines())
        self.assertNotIn('slurm', result.stdout.splitlines())

    def test_numa_placeholder_does_not_run_or_check_project(self):
        workflow = Path(os.environ.get('ODEV_WORKFLOW_TEST_SOURCE',
                            ROOT.parent / 'workflows/python/run.sh'))
        if not workflow.is_file():
            self.skipTest('Standalone Python workflow checkout not present')
        body = workflow.read_text().split('# NUMA execution will be implemented in a separate development step.\n', 1)[1]
        result = subprocess.run(['bash', '-c', body], capture_output=True, text=True,
            env=dict(os.environ, ODEV_PATH=str(ROOT), numa='0', slurm='-'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'To be implemented')
        self.assertEqual(result.stderr, '')


if __name__ == '__main__':
    unittest.main()
