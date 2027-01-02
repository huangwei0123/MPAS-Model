#!/bin/bash
#SBATCH --job-name=mpas-check
#SBATCH --partition=u1-compute
#SBATCH --qos=debug
#SBATCH --nodes=1
#SBATCH --exclusive
#SBATCH --time=00:30:00
#
# Checks that the baseline reproduces itself, that the candidate matches it bit for bit, and that the
# candidate restarts exactly. Submit from this directory:  sbatch -A <account> job_check.sh
set -euo pipefail
here=${SLURM_SUBMIT_DIR:-$(cd "$(dirname "$0")" && pwd)}
source "$here/env.sh"
source "$here/case.sh"
cand="$WORK/build/cand"

partition "$RANKS"
partition "$RANKS_ALT"
prepare_init

stamp() { date -u -d "$(echo "$START_TIME" | tr _ ' ') UTC + $1 hours" "+$2"; }
mid_time=$(stamp 6 %Y-%m-%d_%H:%M:%S)
mid=restart.$(stamp 6 %Y-%m-%d_%H.%M.%S).nc
last=restart.$(stamp 12 %Y-%m-%d_%H.%M.%S).nc

# Each run ends at hour 12 and writes restart files every 6 hours.
run() { # name build ranks [run to restart from at hour 6]
    if [ -n "${4:-}" ]; then
        setup_run "$1" 06
        set_nml namelist.atmosphere config_do_restart true
        set_nml namelist.atmosphere config_start_time "'$mid_time'"
        ln -s "$runs/$4/$mid" .
    else
        setup_run "$1" 12
    fi
    set_stream streams.atmosphere restart output_interval "06:00:00"
    launch "$1" "$3" "$2/atmosphere_model"
    [ -s "$last" ] || { echo "ERROR: run $1 wrote no $last" >&2; exit 1; }
}

run base1 "$base" "$RANKS"
run base2 "$base" "$RANKS"
run base_alt "$base" "$RANKS_ALT"
run base_restart "$base" "$RANKS" base1
run cand1 "$cand" "$RANKS"
run cand_alt "$cand" "$RANKS_ALT"
run cand_restart "$cand" "$RANKS" cand1

status=0
compare() { # label run1 run2
    echo "== $1"
    "$PYTHON" "$here/compare_fields.py" "$runs/$2/$last" "$runs/$3/$last" || status=1
}
{
    echo "mesh $MESH, suite $suite, ranks $RANKS and $RANKS_ALT, threads $OMP_NUM_THREADS"
    echo "baseline $(git -C "$base" rev-parse --short HEAD), candidate $(git -C "$cand" rev-parse --short HEAD)"
    compare "baseline repeats itself" base1 base2
    compare "baseline, different rank count" base1 base_alt
    compare "baseline, restarted" base1 base_restart
    compare "candidate matches baseline" base1 cand1
    compare "candidate, different rank count" cand1 cand_alt
    compare "candidate, restarted" cand1 cand_restart
    [ $status -eq 0 ] && echo "ALL PASS" || echo "SOME CHECKS FAILED"
} > "$results/summary.log" 2>&1
cat "$results/summary.log"
echo "Bring back: $results"
exit $status
