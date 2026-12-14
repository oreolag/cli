"""Sourced Slurm options remain data and populate only the caller's options array."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class SlurmOptionsReadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        source = self.root / 'src'
        source.mkdir()
        for name in ('slurm_options_read.sh', 'odev_messages.py'):
            shutil.copy(ROOT / 'src' / name, source / name)
        self.options = self.root / 'project with spaces/slurm.options'
        self.options.parent.mkdir()
        binaries = self.root / 'bin'
        binaries.mkdir()
        python = binaries / 'python3'
        python.write_text('#!/bin/sh\nexec ' + sys.executable + ' "$@"\n')
        python.chmod(0o755)
        self.env = dict(os.environ, ODEV_PATH=str(self.root), OPTIONS_FILE=str(self.options),
                        PATH=str(binaries) + os.pathsep + os.environ['PATH'],
                        OMP_NUM_THREADS='7', OPENBLAS_NUM_THREADS='9')

    def read(self, content, present=True):
        if present:
            self.options.write_text(content)
        script = '''if source "$ODEV_PATH/src/slurm_options_read.sh" "$OPTIONS_FILE"; then
  python3 - "${slurm_options[@]}" <<'PYRESULT'
import json,os,sys
print(json.dumps({'options':sys.argv[1:], 'omp':os.environ['OMP_NUM_THREADS'],
                  'blas':os.environ['OPENBLAS_NUM_THREADS']}))
PYRESULT
else
  echo CALLER_STILL_RUNNING
  exit 1
fi'''
        return subprocess.run(['bash', '-c', script], env=self.env,
                              cwd=self.root, capture_output=True, text=True)

    def test_options_comments_whitespace_and_final_line(self):
        result = self.read('  # resources\n\n --partition=debug \r\n--nodes=1\n--cpus-per-task=2\n--exclusive')
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(data['options'], ['--partition=debug', '--nodes=1', '--cpus-per-task=2', '--exclusive'])
        self.assertEqual((data['omp'], data['blas']), ('7', '9'))

    def test_reserved_options_are_rejected(self):
        for option in ('--job-name=test', '--output=x', '--error=x', '--chdir=/tmp'):
            result = self.read(option)
            self.assertEqual(result.returncode, 1)
            self.assertIn('managed by odev', result.stderr)
            self.assertIn('CALLER_STILL_RUNNING', result.stdout)

    def test_bad_syntax_or_cpu_counts_are_rejected(self):
        for option in ('partition=debug', '--partition=', '--ntasks=0', '--cpus-per-task=abc',
                       '--nodes', '--nodes=1 --ntasks=2'):
            result = self.read(option)
            self.assertEqual(result.returncode, 1, option)
            self.assertIn('Invalid value', result.stderr)

    def test_file_contents_are_not_executed(self):
        result = self.read('--constraint=$(touch${IFS}SHOULD_NOT_EXIST)')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / 'SHOULD_NOT_EXIST').exists())
        self.assertEqual(json.loads(result.stdout)['options'], ['--constraint=$(touch${IFS}SHOULD_NOT_EXIST)'])

    def test_missing_file_returns_to_the_caller(self):
        result = self.read('', present=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn('File not found', result.stderr)
        self.assertIn('CALLER_STILL_RUNNING', result.stdout)


if __name__ == '__main__':
    unittest.main()
