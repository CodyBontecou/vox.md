#!/usr/bin/env python3
"""Check the Rust core's speed and memory limits through the real Swift binding.

Builds the host Rust library and the Swift consumer, then runs the governed
synthetic inputs and applies the limits in
Packages/contracts/validation/performance-gates.json.

CI runs this on a Mac that is often busy with other work, so it judges values
that other processes cannot inflate: processor time instead of elapsed time,
and memory footprint instead of resident size. Elapsed time and resident size
are printed for information. This is a regression check, not M2 evidence.

VOX_SWIFT_BUILD and CARGO_TARGET_DIR reuse existing build folders.
"""
from __future__ import annotations

import json
import math
import os
import subprocess
import sys
import tempfile
from pathlib import Path

WORKSPACE = Path(__file__).resolve().parents[1]
REPO = WORKSPACE.parents[1]
PACKAGE = REPO / "Packages/VoxboardShared"
SEED = "9c795fa9af3eb6fa1bb450172c12a4a9abc04ac1326b76b8a6b8400d8b207ded"
MIB = 1024 * 1024
LATENCY_RUNS = 20


def limits() -> dict[str, int]:
    gates = json.loads((REPO / "Packages/contracts/validation/performance-gates.json").read_bytes())["gates"]
    return {gate["id"]: gate["value"] for gate in gates}


def nearest_rank_p95(values: list[int]) -> int:
    return sorted(values)[max(0, math.ceil(0.95 * len(values)) - 1)]


def evaluate(latency: list[dict], aggregates: dict[int, dict], resource: dict, gates: dict[str, int]) -> list[str]:
    """Return one message per broken limit."""
    problems = []
    if len(latency) < LATENCY_RUNS:
        problems.append(f"only {len(latency)} of {LATENCY_RUNS} timed runs completed")
    else:
        cpu_ms = nearest_rank_p95([run["loadIndependent"]["cpuNanoseconds"] for run in latency]) / 1e6
        if cpu_ms > gates["rust-materialize-1mib-p95"]:
            problems.append(f"1 MiB p95 is {cpu_ms:.1f} ms of processor time, limit {gates['rust-materialize-1mib-p95']} ms")
    extra = resource["loadIndependent"]["additionalFootprintBytes"]
    if extra > gates["rust-materialize-additional-rss"]:
        problems.append(f"256 MiB needs {extra} extra bytes of memory, limit {gates['rust-materialize-additional-rss']}")
    for size in (MIB, 16 * MIB, 256 * MIB):
        if size not in aggregates or sum(c["bytes"] for c in aggregates[size]["ingressChunks"]) != size:
            problems.append(f"{size}-byte input was not accepted in full")
    for run in [*latency, *aggregates.values(), resource]:
        largest = max(c["bytes"] for c in run["ingressChunks"] + run["drainChunks"])
        if largest > gates["ffi-max-chunk"]:
            problems.append(f"a chunk of {largest} bytes exceeds {gates['ffi-max-chunk']}")
            break
    return problems


def build() -> Path:
    environment = dict(os.environ, VOX_M2_ENABLE_NATIVE_HOST="1")
    target = Path(os.environ.get("CARGO_TARGET_DIR", WORKSPACE / "target"))
    scratch = os.environ.get("VOX_SWIFT_BUILD", str(PACKAGE / ".build"))
    # From the workspace, so rust-toolchain.toml selects the pinned compiler.
    subprocess.run(
        ["cargo", "build", "--locked", "--release", "--package", "vox-core-uniffi"],
        cwd=WORKSPACE, env=environment, check=True,
    )
    swift = ["swift", "build", "--package-path", str(PACKAGE), "--scratch-path", scratch, "--configuration", "release"]
    subprocess.run(
        [*swift, "--product", "VoxboardM2MaterializationEvidence", "-Xlinker", str(target / "release/libvox_core_uniffi.a")],
        env=environment, check=True,
    )
    binaries = subprocess.run([*swift, "--show-bin-path"], env=environment, check=True, text=True, capture_output=True)
    return Path(binaries.stdout.strip()) / "VoxboardM2MaterializationEvidence"


def run(host: Path, folder: Path, name: str, purpose: str, size: int) -> dict:
    control, source, output, report = (folder / f"{name}.{suffix}" for suffix in ("control", "in", "out", "report"))
    subprocess.run(
        [sys.executable, str(WORKSPACE / "scripts/generate-m2-materialization-input.py"), "--seed-sha256", SEED,
         "--run-id", name, "--purpose", purpose, "--stream-bytes", str(size),
         "--control-output", str(control), "--input-output", str(source)],
        check=True,
    )
    subprocess.run([str(host), str(control), str(source), str(output), str(report)], check=True)
    result = json.loads(report.read_bytes())
    for path in (control, source, output, report):
        path.unlink()
    return result


def main() -> int:
    host = build()
    with tempfile.TemporaryDirectory(prefix="vox-materialization-") as name:
        folder = Path(name)
        run(host, folder, "warmup-000", "warmup", MIB)
        latency = [run(host, folder, f"latency-{n:02d}", "latency", MIB) for n in range(1, LATENCY_RUNS + 1)]
        aggregates = {size * MIB: run(host, folder, f"aggregate-{size:03d}", "aggregateCoverage", size * MIB) for size in (1, 16, 256)}
        resource = run(host, folder, "resource-256", "resource", 256 * MIB)
    cpu = nearest_rank_p95([r["loadIndependent"]["cpuNanoseconds"] for r in latency]) / 1e6
    wall = nearest_rank_p95([r["durationNanoseconds"] for r in latency]) / 1e6
    print(f"1 MiB p95: {cpu:.1f} ms processor time (elapsed {wall:.1f} ms)")
    print(f"256 MiB extra memory: {resource['loadIndependent']['additionalFootprintBytes']} bytes "
          f"(resident size: {resource['rss']['additionalBytes']})")
    problems = evaluate(latency, aggregates, resource, limits())
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if not problems:
        print("Speed, memory and chunk limits hold.")
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
