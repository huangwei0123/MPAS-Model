#!/usr/bin/env python3
"""Summarize timing runs and an mpiP report: summarize.py RESULTS_DIR MPIP_REPORT

Writes rank_times.csv and selected_ranks.log to RESULTS_DIR and prints a summary.
"""
import glob
import os
import re
import statistics
import sys

results, report = sys.argv[1:]


def timer(path, name):
    """Sum a timer over all its parents, in an MPAS timer table."""
    pattern = re.compile(rf"^ ?[ \d]\d +{re.escape(name)}  +([\d.]+)")
    return sum(float(m[1]) for m in map(pattern.match, open(path)) if m)


runs = sorted(glob.glob(os.path.join(results, "time*.timers.log")))
print("\nTiming runs, seconds (slowest rank):")
times = []
for path in runs:
    total, halo = timer(path, "time integration"), timer(path, "halo_exchange")
    if total <= 0:
        sys.exit(f"ERROR: no 'time integration' timer in {path}")
    times.append(total)
    print(f"  {os.path.basename(path).split('.')[0]:8} time integration {total:9.3f}   halo_exchange {halo:9.3f}")
mean = statistics.mean(times)
spread = 100 * (max(times) - min(times)) / mean
print(f"  mean {mean:.3f}, run-to-run spread {spread:.1f}%")

# Rows of "Task AppTime MPITime MPI%", ending with a "*" total.
text = open(report, errors="replace").read()
table = re.search(r"@--- MPI Time \(seconds\).*?\n((?: +\d+ .*\n)+) +\* ", text, re.S)
if not table:
    sys.exit(f"ERROR: no MPI time table in {report}")
rows = []
for line in table[1].splitlines():
    rank, app, mpi = line.split()[:3]
    rows.append((int(rank), float(app) - float(mpi), float(mpi)))

with open(os.path.join(results, "rank_times.csv"), "w") as f:
    f.write("rank,non_mpi_seconds,mpi_seconds\n")
    f.writelines(f"{r},{c:.3f},{m:.3f}\n" for r, c, m in rows)

print(f"\nPer rank, whole program including startup, from mpiP ({len(rows)} ranks):")
for label, k in (("computation (non-MPI)", 1), ("MPI, including waiting", 2)):
    v = [row[k] for row in rows]
    print(f"  {label:24} min {min(v):9.3f}  mean {statistics.mean(v):9.3f}  max {max(v):9.3f}")
work = [c for _, c, _ in rows]
mpi_share = 100 * sum(m for *_, m in rows) / sum(c + m for _, c, m in rows)
print(f"  MPI share {mpi_share:.1f}%, load imbalance (max/mean computation) {max(work) / statistics.mean(work):.3f}")

order = sorted(rows, key=lambda row: row[1])
picks = {"least": order[0], "median": order[len(order) // 2], "most": order[-1]}
with open(os.path.join(results, "selected_ranks.log"), "w") as f:
    f.writelines(f"{label} {row[0]}\n" for label, row in picks.items())
