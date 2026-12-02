"""NUMA-local device selection must resolve references, not global positions."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from cmdb_get_device_id import get_device_id


class DeviceMappingTests(unittest.TestCase):
    def setUp(self):
        self.data = {"devices": {
            "cpu": {"numa": [{"id": 0, "endata": [3, 7]},
                              {"id": 1, "endata": [9]}]},
            "endata": [{"id": 9}, {"id": 7}, {"id": 3}],
        }}

    def test_resolves_local_position_and_numa_id(self):
        self.assertEqual(get_device_id(self.data, 0, "endata", 0), 3)
        self.assertEqual(get_device_id(self.data, 0, "endata", 1), 7)
        self.assertEqual(get_device_id(self.data, 1, "endata", 0), 9)

    def test_rejects_missing_numa_device_and_reference(self):
        for numa, category, index, error in [
            (2, "endata", 0, "invalid_numa"),
            (0, "gpu", 0, "invalid_typed_device_index"),
            (1, "endata", 1, "invalid_typed_device_index"),
            (0, "endata", -1, "invalid_typed_device_index"),
        ]:
            with self.subTest(numa=numa, category=category, index=index):
                with self.assertRaises(ValueError) as caught:
                    get_device_id(self.data, numa, category, index)
                self.assertEqual(caught.exception.args[0], error)
        self.data["devices"]["endata"] = []
        with self.assertRaises(ValueError) as caught:
            get_device_id(self.data, 0, "endata", 0)
        self.assertEqual(caught.exception.args[0], "invalid_device")


if __name__ == "__main__":
    unittest.main()
