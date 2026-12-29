# Baseline 1: halo-exchange timer and reproducibility check

Adds a `halo_exchange` timer to MPAS-Atmosphere, and checks on one CPU node that:

- the baseline (`f34984b2c`) gives identical results when repeated, on a different rank count, and after a restart;
- the version with the timer gives results identical to the baseline.

Later experiments rely on these checks. This is not a speed test.

## The timer

Every exchange that goes through `exchange_halo_group` is timed in `src/core_atmosphere/mpas_atm_halos.F`.
The timer appears once under each parent timer, so add the entries up for the total.

- It includes packing, MPI, unpacking, and waiting for slower neighbors. A large value can mean load imbalance
  rather than a slow network.
- In OpenMP builds with more than one thread, the two exchanges inside monotonic scalar transport are not timed,
  because a timer there would deadlock.
- Exchanges made by the diagnostics code, and global reductions, are not included.
- In OpenACC builds it nests inside the existing `halo_exchanges + ACC_data_xfer` timers. The difference between
  the two is mostly host-device copying when GPU-aware MPI is off.

## Run it on Ursa

1. Edit `env.sh`: replace each `TODO`, and load your modules. Keep these edits out of git.
2. Download and unpack the 120 km mesh into `MESH_DIR`:
   https://www2.mmm.ucar.edu/projects/mpas/atmosphere_meshes/x1.40962.tar.gz
3. Build on the service partition, which has network access:

       sbatch -A <account> -p u1-service -n 16 --mem=32G -t 02:00:00 build.sh

4. Submit from this directory: `sbatch -A <account> job_check.sh`
5. Bring back the `results` directory that the job prints. It holds `summary.log` and one timer table per run.
   Read the files before sharing them: `summary.log` can contain file paths if a comparison fails.

By default the job creates an idealized baroclinic wave, which needs no input data but runs without physics. To
include the `mesoscale_reference` physics, set `INIT_FILE` to a 120 km real-data init file and `START_TIME` to
match it, then submit again. Do this before relying on the baseline for physics work.

If the `debug` queue or 30 minutes does not suit, override them: `sbatch -A <account> -q batch -t 01:00:00 job_check.sh`

## Tested so far

On a workstation, not on Ursa: GNU Fortran 16.2, single precision, 480 km mesh, idealized case without physics,
4 and 2 ranks, one thread. All six comparisons were bit-for-bit identical (214 variables in the 12-hour restart file).

**Keep `OMP_NUM_THREADS=1` for these checks.** In the same setup, the unmodified baseline built with `OPENMP=true`
was not reproducible with 2 ranks and 2 threads: identical runs differed, and one produced NaN and crashed. The
version with the timer also produced NaN once. The cause is not known, and other compilers have not been tried. A
threaded run of the timer version with 1 rank and 2 threads finished without deadlock.
