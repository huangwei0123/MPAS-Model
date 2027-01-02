# Settings for running perf/001-baseline on a PC (WSL) instead of Ursa. Activate the conda environment, then:
#   source perf/local/env_pc.sh
# Anything you export before sourcing this file is kept.
if [ -z "${CONDA_PREFIX:-}" ] || [ ! -x "$CONDA_PREFIX/bin/mpif90" ]; then
    echo "ERROR: run 'conda activate mpas-model' first" >&2
    return 1
fi
export PNETCDF=$CONDA_PREFIX
export MAKE_TARGET=gnu
export LAUNCH="mpiexec --use-hwthread-cpus -n"
export WORK="${WORK:-$HOME/mpas/profile_000}"
export MESH="${MESH:-x1.10242}"                         # 240 km
export MESH_DIR="${MESH_DIR:-$HOME/mpas/meshes/$MESH}"
export DT="${DT:-1200}"
export RANKS="${RANKS:-4}"                             # one per core
export RANKS_ALT="${RANKS_ALT:-2}"
export JOBS="${JOBS:-3}"                                # per build; two builds run at once
export REPEATS="${REPEATS:-3}"
export PROFILE_HOURS="${PROFILE_HOURS:-24}"
export MPIP_LIB="${MPIP_LIB:-$HOME/mpas/mpiP/libmpiP.so}"
