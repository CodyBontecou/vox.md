"""The mini's Rust core check must fail on each broken limit and ignore machine load."""
import copy
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "materialization_limits", ROOT / "Packages/vox-core-rust/scripts/check-materialization-limits.py"
)
check = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(check)
MIB = check.MIB


def result(size, cpu_ms=5, footprint=2 * MIB):
    return {
        "durationNanoseconds": 5_000_000,
        "ingressChunks": [{"bytes": MIB}] * (size // MIB),
        "drainChunks": [{"bytes": 400}],
        "loadIndependent": {"cpuNanoseconds": cpu_ms * 1_000_000, "additionalFootprintBytes": footprint},
        "rss": {"additionalBytes": footprint},
    }


class MaterializationLimitTests(unittest.TestCase):
    def setUp(self):
        self.latency = [result(MIB) for _ in range(20)]
        self.aggregates = {size: result(size) for size in (MIB, 16 * MIB, 256 * MIB)}
        self.resource = result(256 * MIB)

    def problems(self):
        return check.evaluate(self.latency, self.aggregates, self.resource, check.limits())

    def test_limits_come_from_the_governed_gates(self):
        gates = check.limits()
        self.assertEqual(gates["rust-materialize-1mib-p95"], 100)
        self.assertEqual(gates["rust-materialize-additional-rss"], 64 * MIB)
        self.assertEqual(gates["ffi-max-chunk"], MIB)

    def test_healthy_results_pass(self):
        self.assertEqual(self.problems(), [])

    def test_busy_machine_does_not_fail(self):
        for run in self.latency:
            run["durationNanoseconds"] = 5_000_000_000
        self.resource["rss"]["additionalBytes"] = 256 * MIB
        self.assertEqual(self.problems(), [])

    def test_slow_code_fails(self):
        self.latency[0] = result(MIB, cpu_ms=101)
        self.assertEqual(self.problems(), [], "p95 allows one outlier in twenty")
        self.latency[1] = result(MIB, cpu_ms=101)
        self.assertEqual(len(self.problems()), 1)

    def test_extra_memory_fails(self):
        self.resource = result(256 * MIB, footprint=64 * MIB + 1)
        self.assertEqual(len(self.problems()), 1)

    def test_missing_runs_partial_input_and_large_chunks_fail(self):
        healthy = copy.deepcopy(self.latency)
        self.latency = self.latency[:19]
        self.assertEqual(len(self.problems()), 1)
        self.latency = healthy
        self.aggregates[256 * MIB]["ingressChunks"] = [{"bytes": MIB}] * 255
        self.assertEqual(len(self.problems()), 1)
        self.aggregates[256 * MIB] = result(256 * MIB)
        self.latency[0]["drainChunks"] = [{"bytes": MIB + 1}]
        self.assertEqual(len(self.problems()), 1)


if __name__ == "__main__":
    unittest.main()
