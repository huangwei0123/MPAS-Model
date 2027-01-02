#!/bin/bash
#SBATCH --job-name=mpas-profile
#SBATCH --partition=u1-compute
#SBATCH --qos=batch
#SBATCH --nodes=1
#SBATCH --exclusive
#SBATCH --time=01:00:00
#
# Records the performance baseline: repeated timing runs, then computation and MPI time for every rank
# (mpiP), then hot routines (gprof). Needs "build.sh", "build.sh gprof mpip", and MPIP_LIB in env.sh.
# Submit from this directory:  sbatch -A <account> job_profile.sh
set -euo pipefail
here=${SLURM_SUBMIT_DIR:-$(cd "$(dirname "$0")" && pwd)}
source "$here/env.sh"
source "$here/case.sh"
exe="$WORK/build/cand/atmosphere_model"
mpip_exe="$WORK/build/mpip/atmosphere_model"
gprof_exe="$WORK/build/gprof/atmosphere_model"
[ -f "$MPIP_LIB" ] || { echo "ERROR: set MPIP_LIB in env.sh" >&2; exit 1; }
for f in "$exe" "$mpip_exe" "$gprof_exe"; do
    [ -x "$f" ] || { echo "ERROR: $f is missing; run build.sh, then build.sh gprof mpip" >&2; exit 1; }
done

partition "$RANKS"
prepare_init

setup_quiet_run() { # name; no output files, so that I/O does not hide the model
    local stream
    setup_run "$1" "$PROFILE_HOURS"
    for stream in output diagnostics restart; do
        set_stream streams.atmosphere "$stream" output_interval none
    done
}

for i in $(seq "$REPEATS"); do
    setup_quiet_run "time$i"
    launch "time$i" "$RANKS" "$exe"
done

# Preload mpiP into the model only, not into the launcher.
setup_quiet_run mpip
launch mpip "$RANKS" env MPIP="-k 0" LD_PRELOAD="$MPIP_LIB" "$mpip_exe"

# One gprof data file per rank; without this the ranks overwrite each other.
setup_quiet_run gprof
cat > per_rank.sh <<'SH'
#!/bin/sh
export GMON_OUT_PREFIX="gmon.rank${SLURM_PROCID:-${OMPI_COMM_WORLD_RANK:-${PMI_RANK:-unknown}}}"
exec "$@"
SH
chmod +x per_rank.sh
launch gprof "$RANKS" ./per_rank.sh "$gprof_exe"

{
    echo "commit $(git -C "$WORK/build/cand" rev-parse --short HEAD), target $MAKE_TARGET, mesh $MESH, suite $suite"
    echo "ranks $RANKS, threads $OMP_NUM_THREADS, $PROFILE_HOURS simulated hours"
    "$PYTHON" "$here/summarize.py" "$results" "$runs"/mpip/*.mpiP
} > "$results/profile_summary.log"

report() { gprof -b "$1" "$gprof_exe" "${@:2}"; }
cd "$runs/gprof"
n=$(find . -name 'gmon.rank*' | wc -l)
[ "$n" -eq "$RANKS" ] || { echo "ERROR: $n gprof files for $RANKS ranks, see $PWD" >&2; exit 1; }
report -p gmon.rank* > "$results/gprof_flat_all_ranks.log"
report -q gmon.rank* > "$results/gprof_calls_all_ranks.log"
# One flat profile per rank. selected_ranks.log names the ranks with the least, median and most computation.
mkdir "$results/gprof_ranks"
for rank in $(seq 0 $((RANKS - 1))); do
    report -p "gmon.rank$rank".* > "$results/gprof_ranks/rank$rank.log"
done
# Which cells each rank owned, needed to draw these numbers on the globe.
if [ "$RANKS" -gt 1 ]; then
    cp "$runs/$MESH.graph.info.part.$RANKS" "$results/"
fi

cat "$results/profile_summary.log"
echo "Bring back: $results"
