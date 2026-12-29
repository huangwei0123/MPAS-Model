# Shared by the job scripts: input files and model runs. Source after env.sh.
ulimit -s unlimited 2>/dev/null || true
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-1}"
if [ "$OMP_NUM_THREADS" -gt 1 ]; then
    echo "WARNING: threaded runs may not be reproducible, see README.md" >&2
fi

base="$WORK/build/base"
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

# Set init and suite, creating idealized initial conditions if INIT_FILE is empty.
prepare_init() {
    if [ -n "$INIT_FILE" ]; then
        init=$INIT_FILE suite=mesoscale_reference
        return
    fi
    init="$runs/init/init.nc" suite=none
    partition "$RANKS_ALT"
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
}

# Create a run directory and enter it.
setup_run() { # name hours
    mkdir "$runs/$1"
    cd "$runs/$1"
    cp "$base"/default_inputs/{namelist.atmosphere,streams.atmosphere,stream_list.atmosphere.*} .
    ln -s "$base"/src/core_atmosphere/physics/physics_wrf/files/* .
    set_nml namelist.atmosphere config_start_time "'$START_TIME'"
    set_nml namelist.atmosphere config_run_duration "'$2:00:00'"
    set_nml namelist.atmosphere config_dt "$DT"
    set_nml namelist.atmosphere config_physics_suite "'$suite'"
    set_nml namelist.atmosphere config_block_decomp_file_prefix "'$runs/$MESH.graph.info.part.'"
    set_stream streams.atmosphere input filename_template "$init"
}

# Run a command in the current run directory, and save its timer table as results/<name>.timers.log.
launch() { # name ranks command...
    $LAUNCH "$2" "${@:3}" || { echo "ERROR: run $1 failed, see $PWD" >&2; exit 1; }
    grep -q "Logging complete" log.atmosphere.0000.out ||
        { echo "ERROR: run $1 did not finish, see $PWD" >&2; exit 1; }
    if grep -qE "global min, max .*NaN" log.atmosphere.0000.out; then
        echo "ERROR: run $1 produced NaN, see $PWD" >&2
        exit 1
    fi
    # Keep only the timer table: the full log can contain names and paths.
    sed -n '/timer_name/,/^ *$/p' log.atmosphere.0000.out > "$results/$1.timers.log"
}
