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
ulimit -s unlimited 2>/dev/null || true
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-1}"

if [ "$OMP_NUM_THREADS" -gt 1 ]; then
    echo "WARNING: threaded runs may not be reproducible, see README.md" >&2
fi

base="$WORK/build/base" cand="$WORK/build/cand"
runs="$WORK/runs/${SLURM_JOB_ID:-$(date +%Y%m%d-%H%M%S)}"
results="$runs/results"
mkdir -p "$results"

set_nml() { # file key value; fails if the key is absent
    grep -qE "^ *$2 *=" "$1" || { echo "ERROR: $2 not in $1" >&2; exit 1; }
    sed -i -E "s|^( *$2 *=).*|\1 $3|" "$1"
}
set_stream() { # file stream attribute value; fails if nothing matched
    "$PYTHON" - "$@" <<'PY'
import re, sys
path, stream, attr, value = sys.argv[1:]
text = open(path).read()
new, n = re.subn(rf'(name="{stream}"[^>]*?\b{attr}=")[^"]*', lambda m: m[1] + value, text)
if n != 1:
    sys.exit(f"ERROR: {n} matches for {attr} of stream {stream} in {path}")
open(path, "w").write(new)
PY
}
partition() { # ranks
    local graph="$runs/$MESH.graph.info"
    [ -f "$graph" ] || cp "$MESH_DIR/$MESH.graph.info" "$graph"
    if [ "$1" -gt 1 ] && [ ! -f "$graph.part.$1" ]; then
        if [ -f "$MESH_DIR/$MESH.graph.info.part.$1" ]; then
            cp "$MESH_DIR/$MESH.graph.info.part.$1" "$graph.part.$1"
        else
            "$GPMETIS" -minconn -contig -niter=200 "$graph" "$1" > /dev/null
        fi
    fi
}

partition "$RANKS"
partition "$RANKS_ALT"

if [ -n "$INIT_FILE" ]; then
    init=$INIT_FILE suite=mesoscale_reference
else
    init="$runs/init/init.nc" suite=none
    mkdir "$runs/init"
    cd "$runs/init"
    cp "$base/default_inputs/namelist.init_atmosphere" "$base/default_inputs/streams.init_atmosphere" .
    set_nml namelist.init_atmosphere config_init_case 2
    set_nml namelist.init_atmosphere config_start_time "'$START_TIME'"
    set_nml namelist.init_atmosphere config_stop_time "'$START_TIME'"
    set_nml namelist.init_atmosphere config_nvertlevels 26
    set_nml namelist.init_atmosphere config_block_decomp_file_prefix "'$runs/$MESH.graph.info.part.'"
    set_stream streams.init_atmosphere input filename_template "$MESH_DIR/$MESH.grid.nc"
    set_stream streams.init_atmosphere output filename_template init.nc
    $LAUNCH "$RANKS_ALT" "$base/init_atmosphere_model"
    [ -s init.nc ] || { echo "ERROR: no initial conditions, see $runs/init" >&2; exit 1; }
fi

# Each run covers 12 hours and writes restart files at 6 and 12 hours.
run() { # name build ranks [directory to restart from]
    local dir="$runs/$1" exe="$2/atmosphere_model" ranks=$3 from=${4:-} hours=12
    mkdir "$dir"
    cd "$dir"
    cp "$base"/default_inputs/{namelist.atmosphere,streams.atmosphere,stream_list.atmosphere.*} .
    ln -s "$base"/src/core_atmosphere/physics/physics_wrf/files/* .
    if [ -n "$from" ]; then
        hours=06
        set_nml namelist.atmosphere config_do_restart true
        ln -s "$from/$mid" .
        set_nml namelist.atmosphere config_start_time "'$mid_time'"
    else
        set_nml namelist.atmosphere config_start_time "'$START_TIME'"
    fi
    set_nml namelist.atmosphere config_run_duration "'0_$hours:00:00'"
    set_nml namelist.atmosphere config_dt "$DT"
    set_nml namelist.atmosphere config_physics_suite "'$suite'"
    set_nml namelist.atmosphere config_block_decomp_file_prefix "'$runs/$MESH.graph.info.part.'"
    set_stream streams.atmosphere input filename_template "$init"
    set_stream streams.atmosphere restart output_interval "06:00:00"
    $LAUNCH "$ranks" "$exe"
    [ -s "$last" ] || { echo "ERROR: run $1 did not finish, see $dir" >&2; exit 1; }
    # Keep only the timer table: the full log can contain names and paths.
    sed -n '/timer_name/,/^ *$/p' log.atmosphere.0000.out > "$results/$1.timers.log"
}
stamp() { date -u -d "$(echo "$START_TIME" | tr _ ' ') UTC + $1 hours" "+$2"; }
mid_time=$(stamp 6 %Y-%m-%d_%H:%M:%S)
mid=restart.$(stamp 6 %Y-%m-%d_%H.%M.%S).nc
last=restart.$(stamp 12 %Y-%m-%d_%H.%M.%S).nc

run base1 "$base" "$RANKS"
run base2 "$base" "$RANKS"
run base_alt "$base" "$RANKS_ALT"
run base_restart "$base" "$RANKS" "$runs/base1"
run cand1 "$cand" "$RANKS"
run cand_alt "$cand" "$RANKS_ALT"
run cand_restart "$cand" "$RANKS" "$runs/cand1"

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
