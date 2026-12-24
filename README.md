# SCM1500M

SCM1500M is an experimental 500 m storm-scale CM1 workflow. It checks the MRMS CONUS merged-reflectivity composite, selects the single highest-reflectivity grid point when it reaches 50 dBZ, and runs a five-hour CM1 forecast centered on that point. Scheduled entries can optionally override the center.

## Scheduler website

The scheduler interface is in [docs/index.html](docs/index.html). It supports any number of UTC date/time entries, enable/disable per entry, and optional area overrides.

### Enable GitHub Pages

1. Open **Settings → Pages**.
2. Set **Build and deployment → Source** to **GitHub Actions**.
3. Run **Deploy scheduler website** in the Actions tab.
4. Open the Pages URL shown by the deployment.

### Save schedule entries

The page writes `config/schedule.yml` to `main` using the GitHub Contents API. Create a fine-grained personal access token restricted to this repository with **Contents: Read and write**, then paste it into the page when saving. The page keeps the token in memory only; it does not store it in browser storage or write it to the repository.

Times are UTC. The optional square half-width is the distance from the center to each edge (10 miles means a 20-mile-wide square).

## Enable the model pipeline

1. Run **build-CM1-image** in Actions. During the CM1 transition, this image compiles CM1 4.7.1, WPS, CM1DA, and NCAR CM1 21.1, then publishes `ghcr.io/temeculaweatherteen/sCM1500m:latest`. CM1 is installed at `/opt/CM1/bin/cm1.exe`; its runtime support files are under `/opt/CM1/share/`. The forecast still runs CM1 at this stage. The first build is large and can take a long time.
2. Ensure the package is available to Actions in this repository. The forecast workflow uses `packages: read`.
3. Run **Deploy scheduler website** once if Pages has not been deployed yet.
4. Run **schedule** manually once to verify it can read the schedule and dispatch permissions. Normal polling then runs every five minutes.

## CM1 core migration status

The CM1 migration is being done in stages so the operational CM1 forecast is not broken prematurely.

- **Stage 1 — container build:** compile the official NCAR CM1 21.1 source with GNU Fortran, MPI, and NetCDF output support. The executable is installed at `/opt/CM1/bin/cm1.exe`.
- **Current runtime:** CM1/WPS/CM1DA remain the active forecast path. Adding CM1 to the image does not yet change storm detection, initialization, assimilation, or forecast output.
- **Next stages:** create and validate an HRRR-to-CM1 atmospheric-state and lateral-boundary converter; add a CM1 run driver and CM1 output processing; then test radar/data assimilation with a CM1-compatible method before switching the production forecast over.

Do not remove CM1 or CM1DA until CM1 can complete a real-data test case and produce validated output through the existing live publisher.

## Workflow behavior

- `.github/workflows/schedule.yml` polls every five minutes and dispatches due entries from `config/schedule.yml`.
- `scripts/scheduler.py` records dispatched/expired entries in `state/dispatched.json` to avoid repeatedly launching the same schedule item. Entries more than ten minutes late are marked expired.
- `.github/workflows/forecast.yml` accepts either an optional manual center or automatic MRMS detection. It runs a live publisher alongside CM1 and uploads the completed run as a GitHub Actions artifact.
- `scripts/detect_mrms.py` downloads NOAA's latest `MergedReflectivityQCComposite` GRIB2 product, finds the maximum valid pixel inside the CONUS bounds, and requires at least 50 dBZ. It rejects stale MRMS data.
- `scripts/run_sCM1500m.sh` builds a per-run WPS geogrid around the selected center, obtains HRRR f00-f05 native and soil inputs, runs WPS, real.exe and CM1.exe, then downloads nearby NEXRAD Level-II volumes, creates CM1DA radar observations, runs CM1DA 3DVAR with radial velocity and reflectivity enabled, updates lateral boundary conditions, runs CM1.exe, then generates composite-reflectivity frames.
- `scripts/publish_live.sh` publishes progress, CM1 logs, run metadata, and newly generated reflectivity frames to the `live` branch every two minutes (and immediately when the published content changes).
- The default domain is approximately 20 miles square at 500 m grid spacing (65 x 65 points). The five-hour output interval is five minutes.

## Important scientific limitation

MRMS selects the simulation center; MRMS itself is **not assimilated**. The model background comes from HRRR. Nearby NEXRAD Level-II radial velocity and reflectivity are converted to CM1DA `ob.radar` observations and assimilated with CM1DA 3DVAR before the forecast. The workflow intentionally fails if the combined reflectivity + velocity assimilation fails; it does not silently fall back to velocity-only assimilation. This pipeline is experimental until the matching CM1DA 4.7.1 executable successfully reads the generated file and produces a radar-adjusted analysis. The observation converter is based on the SCCM1 RadarX workflow; radar-site selection is performed around the detected storm center.

## Live output

Each forecast run force-updates the repository's `live` branch, just like SCCM1. The branch contains:

- `status.json` with the current stage, approximate model progress, frame count, center, and update time.
- `reflectivity/` with the composite-reflectivity PNGs, `frames.json`, and the frame viewer. Frames are generated as each completed CM1 output file becomes available.
- `run_metadata.json` and selected CM1 logs under `logs/`.

The root `index.html` is a lightweight live dashboard. The publisher refreshes the branch about every two minutes and performs a final update when the run ends. GitHub Actions also uploads raw CM1 NetCDF files and forecast products as `sCM1500m-forecast-N` artifacts (14-day retention). The workflow requires the default `GITHUB_TOKEN` to have repository Contents write permission; this is configured in the workflow's `permissions` block.\n\nThe CM1DA radar-assimilation integration has been committed but has not yet passed a full Docker image build, real radar-reader test, or end-to-end forecast. Treat outputs as experimental until those tests pass.
