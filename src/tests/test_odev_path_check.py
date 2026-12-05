"""Check workspace availability without creating user data or contacting GitHub."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SRC = Path(__file__).resolve().parents[1]


class PathCheckTests(unittest.TestCase):
    def test_workspace_access(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            scripts = base / 'src'
            scripts.mkdir()
            for name in ('odev_path_check.sh', 'odev_messages.py'):
                shutil.copy2(SRC / name, scripts / name)
            # Isolate the configured root from the machine's /opt configuration.
            (scripts / 'odev_path.py').write_text(
                'import os\nprint(os.environ["TEST_DATA_PATH"])\n'
            )
            workspace = base / 'workspace'
            target = workspace / 'projects' / 'example'
            env = dict(os.environ, TEST_DATA_PATH=str(workspace))

            def check(access='write'):
                return subprocess.run(
                    ['bash', str(scripts / 'odev_path_check.sh'), str(target), access],
                    env=env, text=True, capture_output=True,
                )

            result = check()
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, f'Directory not found: {workspace}\n')
            self.assertFalse(workspace.exists())

            workspace.mkdir()
            self.assertEqual(check().returncode, 0)
            self.assertFalse(target.exists())
            self.assertEqual(check('read').returncode, 1)

            target.mkdir(parents=True)
            self.assertEqual(check('read').returncode, 0)
            self.assertEqual(check().stdout, '')
            target.rmdir()
            target.write_text('a file is not a directory')
            self.assertEqual(check().returncode, 1)
            target.unlink()
            target.mkdir()
            if os.geteuid() != 0:
                target.chmod(0o500)
                try:
                    result = check()
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stderr, f'Permission denied: {target}\n')
                    self.assertEqual(check('read').returncode, 0)
                finally:
                    target.chmod(0o700)


if __name__ == '__main__':
    unittest.main()
