"""Fingerprint the inputs shared by all shards of a JasperGold suite.

Use the full manifest, never the shard's subset. Relative file names allow
identical checkouts on different hosts. ProofGrid scheduling, output paths and
the current shard number do not identify the design being proved.
"""

from __future__ import annotations

import hashlib
import json
import os
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]


def file_hash(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def suite_identity(manifest: Path) -> str:
    inputs = {name: file_hash(manifest / name) for name in ("jobs.tsv", "expected.tsv")}
    for name in ("plan.tsv", "certificates.json"):
        if (manifest / name).is_file():
            inputs[name] = file_hash(manifest / name)

    # A path plan may use only a subset of the snapshots on disk. Include every
    # referenced file, even if it is used by a different shard.
    for line in (manifest / "jobs.tsv").read_text().splitlines():
        for field in line.split("\t"):
            key, _, value = field.partition("=")
            if key in {"ZETA_SNAPSHOT", "ZETA_PATH_PLAN"}:
                inputs[f"{key}:{value}"] = file_hash(REPO / value)

    for pattern in (
        "rtl/**/*.sv",
        "rtl/**/*.svh",
        "rtl/**/*.mem",
        "formal/em_compositional/*/*.sv",
        "formal/em_compositional/*.tcl",
        "formal/em_compositional/*.py",
        "formal/euler_maclaurin/mpf_magnitude.sv",
        "run_assume_theorem.sv",
        "zeta_grid_zero_theorem.sv",
        "sim_build/zeta_formal/*.mem",
        "sim_build/zeta_formal/rom_bind.sv",
        "sim_build/zeta_compositional/rom/*.mem",
    ):
        for path in REPO.glob(pattern):
            inputs[str(path.relative_to(REPO))] = file_hash(path)

    # These options can be supplied outside jobs.tsv. The site's Tcl hook can
    # change the model too, so compare its contents across workspaces.
    for key in (
        "ZETA_RESET_ZERO",
        "ZETA_ELABORATE_OPTIONS",
        "ZETA_ROM_BIND",
        "ZETA_ROM_BIND_NO_MD5",
        "ZETA_ROM_BIND_NO_VALUE_CHECK",
        "ZETA_MAX_TRACE_LENGTH",
        "ZETA_ENGINE_MODE",
        "ZETA_PROVE_TIME_LIMIT",
    ):
        inputs[key] = os.environ.get(key, "")
    if site_hook := os.environ.get("ZETA_PROOFGRID_TCL"):
        inputs["ZETA_PROOFGRID_TCL"] = file_hash(Path(site_hook))
    return hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: suite_identity.py <manifest directory>")
    try:
        print(suite_identity(Path(sys.argv[1])))
    except OSError as exc:
        sys.exit(f"Cannot fingerprint suite inputs: {exc}")
