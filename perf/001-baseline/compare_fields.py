#!/usr/bin/env python3
"""Compare every variable in two MPAS NetCDF files.

Default: every variable must be bit-for-bit identical.
--envelope: each variable's RMS difference from BASE may be at most --factor
times the largest RMS difference among the perturbed baseline runs. Variables
that no perturbation changed, and non-float variables, must stay identical.
Exit status: 0 pass, 1 fail, 2 error.
"""
import argparse
import sys

import netCDF4
import numpy as np


def load(ds, name):
    return np.asarray(ds.variables[name][...])


def same(a, b):
    return a.dtype == b.dtype and a.shape == b.shape and a.tobytes() == b.tobytes()


def rms(a, b):
    """RMS difference; infinite if shapes or non-finite points differ."""
    if a.shape != b.shape:
        return np.inf
    a, b = a.astype("f8"), b.astype("f8")
    ok = np.isfinite(a)
    if not np.array_equal(ok, np.isfinite(b)):
        return np.inf
    return float(np.sqrt(np.mean((a[ok] - b[ok]) ** 2))) if ok.any() else 0.0


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("base")
    p.add_argument("cand")
    p.add_argument("--envelope", nargs="+", default=[], metavar="FILE")
    p.add_argument("--factor", type=float, default=1.0)
    a = p.parse_args()
    if a.envelope and len(a.envelope) < 5:
        raise ValueError("--envelope needs at least 5 perturbed runs")

    files = [netCDF4.Dataset(f) for f in [a.base, a.cand] + a.envelope]
    for ds in files:
        ds.set_auto_maskandscale(False)
    base, cand, perturbed = files[0], files[1], files[2:]
    names = set(base.variables)
    if not names:
        raise ValueError(f"{a.base}: no variables")
    for path, ds in zip(a.envelope, perturbed):
        if set(ds.variables) != names:
            raise ValueError(f"{path}: variables differ from {a.base}")

    failures = [f"{n}: only in one file" for n in sorted(names ^ set(cand.variables))]
    identical = within = 0
    for name in sorted(names & set(cand.variables)):
        x, y = load(base, name), load(cand, name)
        if same(x, y):
            identical += 1
            continue
        if x.dtype.kind != "f" or y.dtype != x.dtype:
            failures.append(f"{name}: non-float values or types differ")
            continue
        diff = rms(x, y)
        scale = rms(x, np.zeros_like(x))
        detail = f"{name}: rms diff {diff:.3e} (field rms {scale:.3e})"
        if perturbed:
            limit = a.factor * max(rms(x, load(ds, name)) for ds in perturbed)
            if not np.isfinite(limit):
                raise ValueError(f"{name}: a perturbed run has mismatched or non-finite data")
            if 0 < limit and diff <= limit:
                within += 1
                continue
            detail += f", limit {limit:.3e}"
        failures.append(detail)

    print(f"{identical} identical, {within} within envelope, {len(failures)} failed")
    for line in failures:
        print("  " + line)
    print("FAIL" if failures else "PASS (envelope)" if within else "PASS (bit-for-bit)")
    return 1 if failures else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(2)
