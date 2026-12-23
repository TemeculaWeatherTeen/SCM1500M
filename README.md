# SWRF500M

SWRF500M is a storm-scale weather-modeling project intended to identify significant radar echoes and simulate selected areas at 500 m grid spacing.

## Scheduler website

The scheduler interface is in [docs/index.html](docs/index.html). It supports any number of UTC date/time entries, enable/disable per entry, and optional area overrides.

### Enable GitHub Pages

1. Open **Settings → Pages** in this repository.
2. Under **Build and deployment**, choose **GitHub Actions** as the source.
3. Open the **Actions** tab and run **Deploy scheduler website** (or push a change under `docs/`).
4. Once deployment completes, open the Pages URL shown in the workflow's deployment environment.

### Save schedule entries

The page writes `config/schedule.yml` directly to the `main` branch using the GitHub Contents API. Create a fine-grained personal access token restricted to this repository with **Contents: Read and write**, then paste it into the page when saving. The page keeps the token in memory only; it does not store it in local storage or write it to the repository.

Each entry uses UTC. An optional area override specifies the center latitude/longitude and the square half-width in miles (center to each edge). Without an override, the intended automatic mode uses the strongest MRMS reflectivity in CONUS when it reaches the 50 dBZ threshold.

**Important:** The website and schedule file are now in place, but scheduled entries do not launch forecasts yet. The polling/dispatch workflow and forecast workflow integration still need to be implemented. Do not treat a saved schedule as an active forecast until those workflows are added and tested.
