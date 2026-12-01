"""Run with PyYAML installed: python3 -m unittest discover -s src/tests."""
from datetime import datetime, timedelta, timezone
import os
from pathlib import Path
import socket
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[2]
BASH_MAJOR = int(subprocess.check_output(["bash", "-c", "echo ${BASH_VERSINFO[0]}"], text=True))


class BookingCommandsTest(unittest.TestCase):
    def test_booking_service_ids(self):
        entry = {"name": "example-booking", "id": "01", "managed_servers": [],
                 "maximum_duration_hours": 5}
        cases = [([entry], True)]
        for invalid in [None, 1, True, "", "00", "-1", "A1"]:
            candidate = {**entry, "id": invalid}
            if invalid is None:
                del candidate["id"]
            cases.append(([candidate], False))
        for other_id in ["01", "1", "02"]:
            cases.append(([entry, {**entry, "name": "other-booking", "id": other_id}], other_id == "02"))
        for servers, valid in cases:
            with self.subTest(servers=servers):
                self.db.write_text(yaml.safe_dump({"servers": servers}))
                result = subprocess.run(
                    [sys.executable, str(ROOT / "src/booking_is_server.py"), "--db", str(self.db)],
                    capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, valid, result.stderr)
                if not valid:
                    self.assertIn("ERROR:", result.stderr)

    def test_share_user_validation_before_prompt(self):
        source = (ROOT / "cmd/reserve/share.sh").read_text()
        checks = source.split("# validate supplied users before asking for missing fields\n", 1)[1].split("# check supplied values first", 1)[0]
        identity = Path(self.temp.name) / "id"
        identity.write_text('''#!/bin/bash
case "$3" in
  javier|quico) echo "users odev-users" ;;
  outsider) echo "users" ;;
  *) exit 1 ;;
esac
''')
        identity.chmod(0o755)
        cases = [
            ("add=javier", None, "booking,add"),
            ("remove=quico", None, "booking,remove"),
            ("", None, "booking,add"),
            ("add=javier\nremove=quico", "Conflicting flags: --add and --remove", None),
            ("add=javier,quico", "Invalid user: javier,quico", None),
            ("remove=outsider", "Invalid user: outsider", None),
            ("add=missing", "Invalid user: missing", None),
        ]
        for flags, error, mandatory in cases:
            with self.subTest(flags=flags):
                result = subprocess.run(
                    ["bash", "-c", 'parsed_flags="$1"; mandatory_flags=booking\n' + checks +
                     '\necho "DIALOG:$mandatory_flags"\n', "test", flags],
                    env={**self.env, "PATH": self.temp.name + os.pathsep + os.environ["PATH"]},
                    capture_output=True, text=True)
                if error:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(error, result.stderr)
                    self.assertNotIn("DIALOG", result.stdout)
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("DIALOG:" + mandatory, result.stdout)

    def test_description_batch_and_lazy_booking_metadata(self):
        checkout = Path(self.temp.name) / "metadata"
        (checkout / "src").mkdir(parents=True)
        workflow = checkout / "users/workflows/example"
        workflow.mkdir(parents=True)
        (workflow / "cmd_spec.sh").write_text(":\n")
        source = (ROOT / "src/cmd_spec.sh").read_text()
        (checkout / "src/cmd_spec.sh").write_text(
            'echo source >> "$ODEV_PATH/spec_reads"\n' + source)
        for name in ["cmd_description_read.sh", "cmd_flags_read.sh", "cmd_mandatory_flags_read.sh"]:
            (checkout / "src" / name).symlink_to(ROOT / "src" / name)
        (checkout / "src/odev_path.py").symlink_to(ROOT / "src/odev_path.py")
        (checkout / "odev_path.yml").write_text(yaml.safe_dump({"data_path": str(checkout / "users")}))
        scripts = {
            "read_yml.py": 'echo "$ODEV_PATH/users/workflows"',
            "booking_timezone.sh": 'echo read >> "$ODEV_PATH/timezone_reads"\necho Europe/Madrid',
        }
        for name, body in scripts.items():
            helper = checkout / "src" / name
            helper.write_text("#!/bin/bash\n" + body + "\n")
            helper.chmod(0o755)
        env = {**self.env, "ODEV_PATH": str(checkout), "BOOKING_TIMEZONE": "",
               "TEST_ODEV_PATH_CONFIG": str(checkout / "odev_path.yml")}
        def metadata(script, key):
            result = subprocess.run(["bash", str(checkout / "src" / script), str(checkout), key],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout
        batch = metadata("cmd_description_read.sh", "ALL")
        self.assertEqual(len(batch.splitlines()), 13)
        self.assertEqual((checkout / "spec_reads").read_text().splitlines(), ["source"])
        self.assertFalse((checkout / "timezone_reads").exists())
        names = dict(line.split("=", 1) for line in batch.splitlines())
        self.assertIn("reserve", names)
        for key, name in [("BUILD", "build"), ("CREATE", "create"), ("GH", "gh_description")]:
            self.assertEqual(metadata("cmd_description_read.sh", key).strip(), names[name])
        self.assertFalse((checkout / "timezone_reads").exists())
        self.assertIn("Reserve a server for a specific time", metadata("cmd_description_read.sh", "RESERVE_ADD"))
        self.assertEqual((checkout / "timezone_reads").read_text().splitlines(), ["read"])
        self.assertIn("start,,", metadata("cmd_flags_read.sh", "RESERVE_ADD"))
        self.assertEqual(metadata("cmd_mandatory_flags_read.sh", "RESERVE_ADD").strip(), "server,start")

    def test_shared_booking_timezone(self):
        self.db.write_text("timezone: Europe/Madrid\nservers: []\n")
        result = subprocess.run(["bash", str(ROOT / "src/booking_timezone.sh"), str(ROOT)],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "Europe/Madrid")
        self.db.write_text("timezone: invalid/timezone\nservers: []\n")
        result = subprocess.run(["bash", str(ROOT / "src/booking_timezone.sh"), str(ROOT)],
                                env=self.env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("invalid booking timezone", result.stderr)
        self.db.write_text("servers: []\n")
        result = subprocess.run(["bash", str(ROOT / "src/booking_timezone.sh"), str(ROOT)],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.stdout.strip(), "UTC")

    def test_booking_defaults_use_inventory_timezone(self):
        self.db.write_text("timezone: Europe/Madrid\nservers: []\n")
        # Fix the instant at 11:42 UTC; Madrid's booking default must be 13:45.
        clock = Path(self.temp.name) / "date"
        clock.write_text(f"#!{sys.executable}\n" + '''import datetime, os, sys
from zoneinfo import ZoneInfo
now = datetime.datetime(2026, 10, 20, 11, 42, tzinfo=datetime.timezone.utc)
print(now.astimezone(ZoneInfo(os.environ.get('TZ', 'UTC'))).strftime(sys.argv[1][1:]))
''')
        clock.chmod(0o755)
        source = (ROOT / "src/cmd_spec.sh").read_text()
        spec = Path(self.temp.name) / "spec.sh"
        spec.write_text(source.split("# reserve (", 1)[1].split("# build", 1)[0].split("\n", 1)[1])
        result = subprocess.run(["bash", "-c", 'source "$1"; printf "%s\\n" "${RESERVE_ADD_FLAGS[@]}"', "test", str(spec)],
            env={**self.env, "TZ": "UTC", "BOOKING_TIMEZONE": "",
                 "PATH": self.temp.name + os.pathsep + os.environ["PATH"]},
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("start,,Start time (HH:MM),-,13:45", result.stdout)
        self.assertIn("date,d,Booking date (YYYY-MM-DD or today/tomorrow),-,2026-10-20", result.stdout)

    def test_booking_add_validates_supplied_start_before_prompt(self):
        # Exercise the command's actual validation blocks with a fixed clock.
        source = (ROOT / "cmd/reserve/add.sh").read_text()
        validation = source.split("# validate supplied or completed start values\n", 1)[1].split("# parse flags", 1)[0]
        early = source.split("# validate supplied input before asking for missing fields\n", 1)[1].split("# check supplied values first", 1)[0]
        clock = Path(self.temp.name) / "date"
        clock.write_text(f"#!{sys.executable}\n" + '''import datetime, os, sys
from zoneinfo import ZoneInfo
args = sys.argv[1:]
if args == ['+%F']:
    print('2026-10-20')
elif args == ['-d', 'tomorrow', '+%F']:
    print('2026-10-21')
elif args == ['+%s']:
    print(int(datetime.datetime(2026, 10, 20, 12, 0, tzinfo=datetime.timezone.utc).timestamp()))
else:
    try:
        value = datetime.datetime.strptime(args[1], '%Y-%m-%d %H:%M')
        print(int(value.replace(tzinfo=ZoneInfo(os.environ['TZ'])).timestamp()))
    except ValueError:
        sys.exit(1)
''')
        clock.chmod(0o755)
        cases = [
            ("start=11:20", "Invalid start time: 2026-10-20 11:20"),
            ("start=11.20", "Invalid value for --start:"),
            ("start=6:55", "Invalid value for --start:"),
            ("start=12:00", None),
            ("start=13:20", None),
            ("date=2026-10-21\nstart=11:20", None),
            ("date=today\nstart=11:20", "Invalid start time: 2026-10-20 11:20"),
            ("date=tomorrow\nstart=11:20", None),
            ("server=incus-01", None),
        ]
        timezone_cases = [("UTC", values, error) for values, error in cases]
        timezone_cases += [
            ("Europe/Madrid", "start=13:20", "Invalid start time: 2026-10-20 13:20"),
            ("Europe/Madrid", "start=14:20", None),
        ]
        for timezone, values, error in timezone_cases:
            with self.subTest(values=values):
                result = subprocess.run(
                    ["bash", "-c", validation + '\npython3() { if [[ "$1" == */booking_is_server.py ]]; then echo "$BOOKING_TIMEZONE"; else command python3 "$@"; fi; }\n'
                     'parsed_flags="$1"\nbooking_db=unused\n' + early + '\necho DIALOG\n',
                     "test", "server=incus-01\n" + values],
                    env={**self.env, "TZ": "UTC", "BOOKING_TIMEZONE": timezone,
                         "PATH": self.temp.name + os.pathsep + os.environ["PATH"]},
                    capture_output=True, text=True)
                if error:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(error, result.stderr)
                    self.assertNotIn("DIALOG", result.stdout)
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("DIALOG", result.stdout)

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.db = Path(self.temp.name) / "booking.yml"
        self.local = socket.gethostname().split(".")[0]
        self.env = {**os.environ, "BOOKING_DB_FILE": str(self.db), "ODEV_PATH": str(ROOT), "TERM": "xterm"}
        self.data_config = Path(self.temp.name) / "odev_path.yml"
        self.data_config.write_text(yaml.safe_dump({"data_path": str(Path(self.temp.name) / "data")}))
        python = Path(self.temp.name) / "python3"
        python.write_text(f"#!{sys.executable}\n" +
            "import os, sys\nargs = sys.argv[1:]\n" +
            "if args and args[0].endswith('/src/odev_path.py'): args += ['--db', os.environ['TEST_ODEV_PATH_CONFIG']]\n" +
            "os.execv(sys.executable, [sys.executable, *args])\n")
        python.chmod(0o755)
        self.env["TEST_ODEV_PATH_CONFIG"] = str(self.data_config)
        self.env["PATH"] = self.temp.name + os.pathsep + os.environ["PATH"]

    def inventory(self, name, machines):
        self.db.write_text(yaml.safe_dump({"servers": [{
            "name": name, "id": "01", "managed_servers": machines,
            "maximum_duration_hours": 5, "terminate_jobs": True,
        }]}))

    def run_command(self, *args, script="cmd/reserve.sh"):
        return subprocess.run(["bash", str(ROOT / script), *args],
                              env=self.env, capture_output=True, text=True)

    @unittest.skipIf(BASH_MAJOR < 4, "Parsing and prompts require Bash 4+ (odev targets Ubuntu)")
    def test_actions_on_booking_hosts(self):
        identity = Path(self.temp.name) / "id"
        identity.write_text('#!/bin/bash\nif [[ "$1" == -nG && "$3" == javier ]]; then echo odev-users; else /usr/bin/id "$@"; fi\n')
        identity.chmod(0o755)
        python = Path(self.temp.name) / "python3"
        python.write_text(f"#!{sys.executable}\n"
                          "import os, sys\n"
                          "if sys.argv[1].endswith('/booking/client.py'):\n"
                          "    print(' '.join(sys.argv[4:]))\n"
                          "else:\n"
                          "    args = sys.argv[1:]\n"
                          "    if args[0].endswith('/src/odev_path.py'): args += ['--db', os.environ['TEST_ODEV_PATH_CONFIG']]\n"
                          "    os.execv(sys.executable, [sys.executable, *args])\n")
        python.chmod(0o755)
        self.env["PATH"] = self.temp.name + os.pathsep + os.environ["PATH"]
        cases = {
            "share": (["--reservation", "391", "--add", "javier"],
                      ["--share 391 add javier"]),
        }
        for name, machines in [(self.local, ["example-managed"])]:
            self.inventory(name, machines)
            for script, args, expected in [
                ("cmd/reserve.sh", [], "--list"),
                ("cmd/reserve/list.sh", ["--date", "yesterday"], "--list --date yesterday"),
                ("cmd/get/reserved.sh", [], "--list --active"),
            ]:
                with self.subTest(script=script, args=args):
                    result = self.run_command(*args, script=script)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.strip(), expected)
            for action in ["share"]:
                with self.subTest(host=name, action=action):
                    args, values = cases[action]
                    result = self.run_command(*args, script=f"cmd/reserve/{action}.sh")
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout, "\n".join(values) + "\n")

    def test_managed_unlisted_and_empty_inventory(self):
        for data in [{"servers": []}, {"servers": [{"name": "other-booking",
                      "id": "01", "managed_servers": [], "maximum_duration_hours": 5}]},
                     {"servers": [{"name": "other-booking", "id": "01",
                      "managed_servers": [self.local], "maximum_duration_hours": 5}]}]:
            self.db.write_text(yaml.safe_dump(data))
            for script, args in [("cmd/reserve.sh", []),
                                 *[(f"cmd/reserve/{action}.sh", []) for action in ["add", "share", "cancel"]]]:
                if any(
                        self.local in entry["managed_servers"] for entry in data["servers"]):
                    continue
                result = self.run_command(*args, script=script)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "Command not available: odev reserve\n")

    def test_invalid_or_missing_inventory(self):
        for content in [None, "servers: [", "servers: invalid"]:
            if content is not None:
                self.db.write_text(content)
            result = self.run_command("add")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("ERROR:", result.stderr)
            self.assertNotIn("odev reserve add", result.stdout)

    def test_help_and_unknown_action(self):
        self.inventory(self.local, [])
        if BASH_MAJOR >= 4:
            help_result = self.run_command("--help")
            self.assertEqual(help_result.returncode, 0, help_result.stderr)
            self.assertIn("USAGE:", help_result.stdout)
            self.assertIn("COMMANDS:", help_result.stdout)
            self.assertNotIn("--date", help_result.stdout)
            list_help = self.run_command("--help", script="cmd/reserve/list.sh")
            self.assertEqual(list_help.returncode, 0, list_help.stderr)
            self.assertIn("--date", list_help.stdout)
            self.assertNotIn("--active", help_result.stdout)
        for action in ["add", "share", "cancel"]:
            resolved = subprocess.run(
                ["bash", str(ROOT / "src/workflow_command_path.sh"), str(ROOT), "reserve", action],
                env=self.env, capture_output=True, text=True)
            self.assertEqual(resolved.returncode, 0)
            self.assertEqual(resolved.stdout.strip(), str(ROOT / f"cmd/reserve/{action}.sh"))
        unknown = subprocess.run(
            ["bash", str(ROOT / "src/workflow_command_path.sh"), str(ROOT), "reserve", "list"],
            env=self.env, capture_output=True, text=True)
        self.assertNotEqual(unknown.returncode, 0)

    def test_flag_specs_and_mandatory_flags(self):
        self.inventory(self.local, [])
        expected = {
            "": ["history"],
            "add": ["server", "date", "start", "duration", "shared"],
            "share": ["add", "booking", "remove"],
            "cancel": ["booking"],
        }
        # Isolate booking definitions from unrelated workflow discovery.
        spec = Path(self.temp.name) / "booking_spec.sh"
        source = (ROOT / "src/cmd_spec.sh").read_text()
        spec.write_text(source.split("# reserve (", 1)[1].split("# build", 1)[0].split("\n", 1)[1])
        for action, names in expected.items():
            with self.subTest(action=action):
                key = "RESERVE_" + action.upper() if action else "RESERVE"
                flags = subprocess.run(
                    ["bash", str(ROOT / "src/cmd_flags_read.sh"), str(ROOT),
                     key, "--db", str(spec)],
                    env={**self.env, "TERM": "xterm"}, capture_output=True, text=True)
                self.assertEqual(flags.returncode, 0, flags.stderr)
                self.assertCountEqual([line.split(",")[0] for line in flags.stdout.splitlines()], names)
                if not action:
                    continue
                mandatory = subprocess.run(
                    ["bash", str(ROOT / "src/cmd_mandatory_flags_read.sh"), str(ROOT),
                     key, "--db", str(spec)],
                    env=self.env, capture_output=True, text=True)
                self.assertEqual(mandatory.returncode, 0, mandatory.stderr)
                expected_mandatory = {"add": "server,start",
                                      "share": "booking", "cancel": "booking"}
                self.assertEqual(mandatory.stdout.strip(), expected_mandatory[action])

    def test_startup_survives_missing_booking_configuration(self):
        checkout = Path(self.temp.name) / "cli"
        (checkout / "src").mkdir(parents=True)
        shutil.copy(ROOT / "odev.sh", checkout / "odev.sh")
        for name in ["is_server.sh", "read_yml.py", "booking_is_server.py", "cmdb_get.py", "odev_path.py"]:
            (checkout / "src" / name).symlink_to(ROOT / "src" / name)
        descriptions = "\n".join(name + "=Description" for name in
            ["build", "get", "ifconfig", "create", "program", "run", "set", "update", "validate", "examine", "gh_description", "delete", "reserve"])
        for name, output in [("is_member.sh", "1"), ("required_tools_print.sh", "0"),
                             ("cmd_description_read.sh", descriptions)]:
            helper = checkout / "src" / name
            helper.write_text('#!/bin/bash\nprintf "%s\\n" "' + output + '"\n')
            helper.chmod(0o755)
        host = checkout / "host.yml"
        host.write_text("devices: {}\n")
        for paths in [{"cmdb": "/opt"}, {"cmdb": "/opt", "booking": str(self.db)}]:
            (checkout / "vars.yml").write_text(yaml.safe_dump({"paths": paths}))
            result = subprocess.run(["bash", str(checkout / "odev.sh"), "--help"],
                env={**self.env, "BOOKING_DB_FILE": "", "CMDB_DB_FILE": str(host),
                     "TERM": "xterm", "USER": "test-user"}, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("CORE COMMANDS", result.stdout)
            self.assertIn("reserve:", result.stdout)
            self.assertNotIn("Is a directory", result.stderr)

    def test_legacy_vars_use_default_inventory_path(self):
        checkout = Path(self.temp.name) / "legacy"
        (checkout / "src").mkdir(parents=True)
        (checkout / "src/read_yml.py").symlink_to(ROOT / "src/read_yml.py")
        (checkout / "vars.yml").write_text("paths: {}\n")
        reader = checkout / "src/booking_is_server.py"
        reader.write_text('import sys\nassert sys.argv[sys.argv.index("--db") + 1] == "/opt/booking.yml"\nprint(1)\n')
        for script, args in [("src/is_server.sh", [str(checkout), "booking"]),
                             ("src/booking_available.sh", [str(checkout)])]:
            result = subprocess.run(["bash", str(ROOT / script), *args],
                env={**self.env, "BOOKING_DB_FILE": ""}, capture_output=True, text=True)
            if script.endswith("is_server.sh"):
                self.assertEqual(result.stdout.strip(), "1")
            else:
                self.assertNotIn("Is a directory", result.stderr)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
