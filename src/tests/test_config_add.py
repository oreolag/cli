"""Exercise config output placement, numbering and cancellation in disposable projects."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ConfigOutputTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        source = self.root / 'cli/src'
        source.mkdir(parents=True)
        self.helper = source / 'config_add.py'
        shutil.copy(ROOT / 'src/config_add.py', self.helper)
        (source.parent / 'vars.yml').write_text('config_index_width: 3\n')
        self.project = self.root / 'project'
        self.project.mkdir()
        self.spec = self.project / 'config_spec.json'
        self.spec.write_text(json.dumps({'slurm': {'nodes': {'type': 'integer', 'default': 1, 'min': 1}},
                                         'matrix_size': {'type': 'integer', 'default': 3, 'min': 1}}))
        self.original = self.spec.read_bytes()

    def generate(self, answers='\n\n', absolute=False):
        return subprocess.run([sys.executable, str(self.helper),
                               str(self.spec) if absolute else 'config_spec.json'],
                              cwd=self.root if absolute else self.project,
                              input=answers, capture_output=True, text=True)

    def test_creates_configs_beside_spec_and_preserves_spec(self):
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'configs/config_001.json')
        output = self.project / result.stdout.strip()
        self.assertEqual(json.loads(output.read_text()), {'slurm': {'nodes': 1}, 'matrix_size': 3})
        self.assertEqual(self.spec.read_bytes(), self.original)
        self.assertFalse((self.project / 'config_001.json').exists())
        self.assertLess(result.stderr.index('slurm.nodes'), result.stderr.index('matrix_size'))

    def test_numbering_uses_configs_and_never_overwrites_existing_indices(self):
        output = self.project / 'configs'
        output.mkdir()
        existing = output / 'config_1.json'
        existing.write_text('preserve')
        (output / 'config_003.json').write_text('preserve')
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'configs/config_002.json')
        self.assertEqual(existing.read_text(), 'preserve')
        self.assertEqual(self.generate().stdout.strip(), 'configs/config_004.json')

    def test_absolute_spec_from_another_directory_uses_project_configs(self):
        result = self.generate(absolute=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.project / 'configs/config_001.json').is_file())
        self.assertFalse((self.root / 'configs').exists())

    def test_cancelled_input_creates_no_output_directory(self):
        result = self.generate(answers='')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.project / 'configs').exists())
        self.assertEqual(self.spec.read_bytes(), self.original)


if __name__ == '__main__':
    unittest.main()
