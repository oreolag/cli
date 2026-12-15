"""Check standalone workflow sections with disposable projects and fake Slurm commands.

The section fixtures also run on macOS Bash 3; no jobs, package installs or
real user projects are changed. The standalone workflows checkout is required.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = Path(os.environ.get('ODEV_WORKFLOWS_REPO', ROOT.parent / 'workflows'))


class PythonWorkflowTests(unittest.TestCase):
    def setUp(self):
        if not (WORKFLOWS / 'python/run.sh').is_file():
            self.skipTest('Standalone workflows checkout not present')
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.cli = self.root / 'cli'
        source = self.cli / 'src'
        source.mkdir(parents=True)
        for name in ('odev_messages.py', 'slurm_config_check.py', 'slurm_options_read.sh',
                     'slurm_options_add.sh', 'read_yml.py', 'cmdb_get.py'):
            shutil.copy(ROOT / 'src' / name, source / name)
        # Simulate tool presence through the same shared-checker interface.
        checker = source / 'required_tools_print.sh'
        checker.write_text('#!/bin/sh\ncommand -v "$2" >/dev/null 2>&1 && echo 1 || echo 0\n')
        checker.chmod(0o755)
        prompt = source / 'cmd_prompt.sh'
        prompt.write_text('#!/bin/sh\necho config >> "$PROMPT_LOG"\nprintf "project=example\\nconfig=1\\n"\n')
        prompt.chmod(0o755)
        self.projects = self.root / 'projects with spaces'
        self.project = self.projects / 'python/example'
        (self.project / 'configs').mkdir(parents=True)
        (self.project / '.venv/bin').mkdir(parents=True)
        shutil.copy(ROOT / 'templates/python/main.py', self.project / 'main.py')
        shutil.copy(ROOT / 'templates/python/main.sbatch', self.project / 'main.sbatch')
        self.config = self.project / 'configs/config_001.json'
        self.config.write_text(json.dumps(dict(matrix_size=3, precision='float64', a_value=1., b_value=2.)))
        (self.project / 'slurm.options').write_text('--partition=debug\n--nodes=1\n--ntasks=1\n--cpus-per-task=2\n--time=00:02:00\n')
        self.data = self.root / 'data'
        self.data.mkdir()
        self.server = self.data / 'worker.yml'
        self.server.write_text('slurm:\n  controller: controller\ndevices:\n  cpu:\n    count: 2\n    numa:\n      - id: 1\n        list: "0-1"\n')
        (self.data / 'slurm.yml').write_text('controllers:\n  - name: controller\n    ip: 10.0.0.1\n    cluster_name: test\n    workers: [worker]\n')
        (self.data / 'slurm.conf').write_text('PartitionName=debug Nodes=worker Default=YES MaxTime=00:10:00 State=UP\n')
        (self.cli / 'vars.yml').write_text(yaml.safe_dump({'paths':{'cmdb':str(self.data),
            'inventory':str(self.root), 'slurm':str(self.data), 'tmp':str(self.root / 'tmp')}}))
        (self.cli / 'booking').mkdir()
        (self.cli / 'booking/client.py').write_text('print("")\n')
        self.binaries = self.root / 'bin'
        self.binaries.mkdir()
        python = self.binaries / 'python3'
        python.write_text('#!/bin/sh\nexec ' + sys.executable + ' "$@"\n')
        python.chmod(0o755)
        fake = ('#!' + sys.executable + '\nimport json,os,sys\nfrom pathlib import Path\n'
                'print("RESULT:"+json.dumps({"tool":Path(__file__).name,"args":sys.argv[1:],'
                '"logs":Path("logs").is_dir(),"omp":os.environ.get("OMP_NUM_THREADS")}))\n')
        for path in (self.binaries / 'srun', self.binaries / 'sbatch', self.project / '.venv/bin/python'):
            path.write_text(fake)
            path.chmod(0o755)
        batch = self.binaries / 'sbatch'
        batch.write_text('#!' + sys.executable + '\n' + "import json,os,sys\nfrom pathlib import Path\nPath(os.environ['SBATCH_CAPTURE']).write_text(json.dumps({\n    'tool':'sbatch', 'args':sys.argv[1:], 'logs':Path('logs').is_dir(),\n    'omp':os.environ.get('OMP_NUM_THREADS')}))\nif os.environ.get('SBATCH_FAIL') == '1':\n    print('Submission rejected', file=sys.stderr)\n    sys.exit(1)\nif os.environ.get('CHANGE_OPTIONS') == '1':\n    Path('slurm.options').write_text('--nodes=99')\nprint(os.environ.get('TEST_JOB_ID', '123'))\n")
        batch.chmod(0o755)
        self.env = dict(os.environ, ODEV_PATH=str(self.cli), PROJECTS_PATH=str(self.projects),
            PROJECT_PATH=str(self.project), SUBCOMMAND='python', name='example', config='1',
            CMDB_PATH=str(self.data), hostname='worker', HOSTNAME='worker', numa='-',
            bold='', normal='', TERM='xterm', PROMPT_LOG=str(self.root / 'prompts'),
            PATH=str(self.binaries) + os.pathsep + os.environ['PATH'], OMP_NUM_THREADS='9',
            PYTHONDONTWRITEBYTECODE='1', SBATCH_CAPTURE=str(self.root / 'sbatch.json'))
        self.run_source = (WORKFLOWS / 'python/run.sh').read_text()

    def execute(self, mode='-', body=None):
        if body is None:
            body = self.run_source.split("# run using the project's prepared Python environment", 1)[1]
        return subprocess.run(['bash', '-c', body], cwd=self.project, env=dict(self.env, slurm=mode),
                              capture_output=True, text=True)

    def result(self, mode):
        result = self.execute(mode)
        self.assertEqual(result.returncode, 0, result.stderr)
        if mode == 'sbatch':
            self.assertIn('Submitted batch job ', result.stdout)
            self.assertNotIn('RESULT:', result.stdout)
            return json.loads((self.root / 'sbatch.json').read_text())
        return json.loads(next(line[7:] for line in result.stdout.splitlines() if line.startswith('RESULT:')))

    def test_local_uses_main_and_configs_without_creating_logs(self):
        data = self.result('-')
        self.assertEqual(data['tool'], 'python')
        self.assertEqual(data['args'], ['main.py', '--config', 'configs/config_001.json'])
        self.assertFalse(data['logs'])

    def test_srun_uses_options_and_keeps_thread_policy_out_of_workflow(self):
        data = self.result('srun')
        self.assertEqual(data['tool'], 'srun')
        self.assertIn('--cpus-per-task=2', data['args'])
        self.assertIn('--job-name=python/example', data['args'])
        self.assertIn('--chdir=' + str(self.project), data['args'])
        self.assertEqual(data['args'][-2:], ['--config', str(self.config)])
        self.assertEqual(data['omp'], '9')
        self.assertFalse((self.project / 'BACKEND_NAME').exists())

    def test_sbatch_creates_logs_and_preserves_existing_output(self):
        data = self.result('sbatch')
        self.assertTrue(data['logs'])
        for option in ('--cpus-per-task=2', '--job-name=python/example',
                       '--output=' + str(self.project / 'logs/main.config_001-%j.out'),
                       '--error=' + str(self.project / 'logs/main.config_001-%j.err')):
            self.assertIn(option, data['args'])
        self.assertEqual(data['args'][-2:], ['main.sbatch', 'configs/config_001.json'])
        self.assertIn('--parsable', data['args'])
        self.assertEqual((self.project / 'logs/main.config_001-123.opt').read_text(),
                         (self.project / 'slurm.options').read_text())
        existing = self.project / 'logs/main.config_001-1.out'
        existing.write_text('keep')
        self.result('sbatch')
        self.assertEqual(existing.read_text(), 'keep')

    def test_batch_log_prefix_uses_the_selected_config_filename(self):
        selected = self.project / 'configs/config_0002.json'
        self.config.rename(selected)
        self.env['config'] = '2'
        data = self.result('sbatch')
        self.assertIn('--output=' + str(self.project / 'logs/main.config_0002-%j.out'), data['args'])
        self.assertIn('--error=' + str(self.project / 'logs/main.config_0002-%j.err'), data['args'])
        self.assertEqual(data['args'][-1], 'configs/config_0002.json')
        self.assertTrue((self.project / 'logs/main.config_0002-123.opt').is_file())
        self.assertFalse((self.project / 'logs/main.config_001-123.opt').exists())

    def test_snapshot_uses_original_options_and_cluster_qualified_job_id(self):
        original = (self.project / 'slurm.options').read_text()
        self.env.update(TEST_JOB_ID='42;cluster', CHANGE_OPTIONS='1')
        result = self.execute('sbatch')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Submitted batch job 42', result.stdout)
        self.assertEqual((self.project / 'logs/main.config_001-42.opt').read_text(), original)
        self.assertNotEqual((self.project / 'slurm.options').read_text(), original)

    def test_failed_batch_submission_creates_no_snapshot_or_local_run(self):
        self.env['SBATCH_FAIL'] = '1'
        result = self.execute('sbatch')
        self.assertEqual(result.returncode, 1)
        self.assertIn('Submission rejected', result.stderr)
        self.assertEqual(list((self.project / 'logs').glob('*.opt')), [])
        self.assertNotIn('Submitted batch job', result.stdout)
        self.assertNotIn('RESULT:', result.stdout)

    def test_missing_tools_or_cmdb_assignment_stop_before_execution(self):
        (self.binaries / 'srun').rename(self.binaries / 'disabled-srun')
        result = self.execute('srun')
        self.assertEqual(result.returncode, 1)
        self.assertIn('Missing tool: srun', result.stderr)
        (self.binaries / 'disabled-srun').rename(self.binaries / 'srun')
        self.server.write_text('slurm:\n  controller: ""\n')
        result = self.execute('srun')
        self.assertEqual(result.returncode, 1)
        self.assertIn('slurm.controller', result.stderr)
        self.assertNotIn('RESULT:', result.stdout)

    def test_invalid_resource_override_and_missing_batch_script_stop(self):
        (self.project / 'slurm.options').write_text('--output=override\n')
        result = self.execute('srun')
        self.assertEqual(result.returncode, 1)
        self.assertIn('managed by odev', result.stderr)
        (self.project / 'slurm.options').write_text('--nodes=1\n')
        (self.project / 'main.sbatch').unlink()
        result = self.execute('sbatch')
        self.assertEqual(result.returncode, 1)
        self.assertIn('File not found: main.sbatch', result.stderr)

    def test_ambiguous_configuration_index_stops(self):
        (self.project / 'configs/config_1.json').write_text('{}')
        result = self.execute()
        self.assertEqual(result.returncode, 1)
        self.assertIn('one matching configuration file', result.stderr)
        self.assertNotIn('RESULT:', result.stdout)

    def test_missing_build_or_configs_precedes_config_prompt(self):
        body = self.run_source.split('# check if exists\n', 1)[1].split(
            "# run using the project's prepared Python environment", 1)[0]
        body = 'flags=(); mandatory_flags=project,config; parsed_flags="project=example"\n' + body
        python = self.project / '.venv/bin/python'
        python.rename(python.with_suffix('.disabled'))
        result = self.execute(body=body)
        self.assertEqual(result.returncode, 1)
        self.assertIn('Missing prerequisite: odev build python --project example', result.stderr)
        self.assertFalse((self.root / 'prompts').exists())
        python.with_suffix('.disabled').rename(python)
        self.config.unlink()
        result = self.execute(body=body)
        self.assertEqual(result.returncode, 1)
        self.assertIn('Missing prerequisite: odev create config --workflow python --project example', result.stderr)
        self.assertFalse((self.root / 'prompts').exists())

    def test_creation_always_copies_batch_and_generates_application_only_spec(self):
        (self.cli / 'templates').mkdir()
        shutil.copytree(ROOT / 'templates/python', self.cli / 'templates/python')
        project = self.projects / 'python/new_project'
        body = (WORKFLOWS / 'python/create.sh').read_text().split('# create folder\n', 1)[1].split('# push to GitHub', 1)[0]
        result = subprocess.run(['bash', '-c', body], env=dict(self.env, name='new_project',
            PROJECT_PATH=str(project), push='0'), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        for filename in ('main.py', 'main.sbatch', 'slurm.options', 'WORKFLOW_NAME', 'GITHUB_PUSH'):
            self.assertTrue((project / filename).is_file(), filename)
        self.assertFalse((project / 'BACKEND_NAME').exists())
        self.assertFalse((project / 'config_spec_slurm.json').exists())
        self.assertEqual(set(json.loads((project / 'config_spec.json').read_text())),
                         {'matrix_size', 'precision', 'a_value', 'b_value'})

    def test_batch_template_has_no_directives_and_forwards_allocated_cpus(self):
        template = ROOT / 'templates/python/main.sbatch'
        self.assertNotIn('#SBATCH', template.read_text())
        result = subprocess.run(['bash', str(template), 'configs/config_001.json'], cwd=self.project,
            env=dict(self.env, SLURM_SUBMIT_DIR=str(self.project), SLURM_JOB_ID='123',
                     SLURM_CPUS_PER_TASK='4'), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('Slurm options:', result.stdout)
        data = json.loads(next(line[7:] for line in result.stdout.splitlines() if line.startswith('RESULT:')))
        self.assertIn('--cpus-per-task=4', data['args'])
        self.assertEqual(data['args'][-1], str(self.config))

    def test_numpy_thread_settings_are_applied_before_import(self):
        stub = self.root / 'numpy-stub'
        stub.mkdir()
        (stub / 'numpy.py').write_text('import json,os\nprint(json.dumps([os.environ.get(k) for k in ["OMP_NUM_THREADS","OPENBLAS_NUM_THREADS","MKL_NUM_THREADS"]]))\n')
        for cpus in (None, '4'):
            environment = dict(self.env, OMP_NUM_THREADS='9', OPENBLAS_NUM_THREADS='9', MKL_NUM_THREADS='9')
            environment.pop('SLURM_CPUS_PER_TASK', None)
            if cpus:
                environment['SLURM_CPUS_PER_TASK'] = cpus
            result = subprocess.run([sys.executable, '-c',
                'import runpy,sys;sys.path.insert(0,sys.argv[1]);runpy.run_path(sys.argv[2],run_name="thread_test")',
                str(stub), str(ROOT / 'templates/python/main.py')], env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout), [cpus or '9'] * 3)

    def test_create_help_uses_project_and_long_only_push(self):
        source = (WORKFLOWS / 'python/cmd_spec.sh').read_text()
        block = source.split('CREATE_PYTHON_FLAGS=(\n', 1)[1].split('\n)', 1)[0]
        flags = re.findall(r'"([^"]+)"', block)
        result = subprocess.run(['bash', str(ROOT / 'src/cmd_help_print.sh'), '--maybe',
            'odev', 'create', 'python', 'Create a Python project', '0', '0', '0',
            *flags, '--', '--help'], env=dict(self.env, TERM='dumb'), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(result.stdout, r'-p,\s+--project')
        self.assertIn('--push', result.stdout)
        self.assertNotIn('--backend', result.stdout)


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

    def test_create_completion_keeps_python_without_legacy_slurm_workflow(self):
        result = subprocess.run(['bash', '-c',
            'source "$ODEV_PATH/odev_completion.sh"; _odev_list_subcommands "$ODEV_PATH/cmd" create'],
            env=dict(os.environ, ODEV_PATH=str(ROOT)), text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('python', result.stdout.splitlines())
        self.assertNotIn('slurm', result.stdout.splitlines())

    def test_numa_placeholder_does_not_run_or_check_project(self):
        workflow = WORKFLOWS / 'python/run.sh'
        if not workflow.is_file():
            self.skipTest('Standalone Python workflow checkout not present')
        body = workflow.read_text().split('# NUMA execution will be implemented in a separate development step.\n', 1)[1]
        result = subprocess.run(['bash', '-c', body], capture_output=True, text=True,
            env=dict(os.environ, ODEV_PATH=str(ROOT), numa='0', slurm='-'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'To be implemented')
        self.assertEqual(result.stderr, '')


if __name__ == "__main__":
    unittest.main()
