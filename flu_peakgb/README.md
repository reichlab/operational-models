# Peak week and peak size model for influenza

Forecasts of the FluSight seasonal targets `peak week inc flu hosp` (a probability for each of the season's 34 candidate Saturdays) and `peak inc flu hosp` (23 quantiles), submitted as **UMass-peakGB**. Unlike the other models in this repository it has no weekly horizons: each week it makes one forecast per location of when the season's peak in hospital admissions will be and how large.

The model is `idmodels.peak.PeakGBQRModel`: gradient-boosted models for peak size and peak timing, trained on NHSN, ILINet and FluSurv-NET seasons before the current one, with simulated NHSN data revisions. See the comments in [main.py](main.py) for the settings that differ from the `idmodels` defaults.

# To run locally without Docker

To test this out locally, run the following with `flu_peakgb` as your working directory.

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt

python main.py --today_date=2026-12-09 --short_run
```

This should result in a model output file and two pdfs with plots (log and linear y axes) under `flu_peakgb/output`. `--short_run` uses 3 bags and 20 revision draws instead of 25 and 200; leave it out for a real forecast.

On macOS, LightGBM needs libomp (`brew install libomp`).

# Running the Docker image on an Apple silicon Mac

An image built with `--platform=linux/amd64` can fail under Docker's emulation with a `jaxlib` error about AVX instructions (`idmodels` imports `jax`, although this model doesn't use it), and model fitting is many times slower than without emulation. Neither applies on x86 machines.

# Late or missing data

- If the latest NHSN release doesn't include the week before the reference date for any location, the run fails.
- A location that is behind the others is forecast from its own latest reported week. The warning about this is only in the run's log, not in the Slack messages.
- If a location has no data at all for the current season, the run fails.

# requirements.txt and renv.lock details

`requirements.txt` and `renv.lock` were generated according to [README.md](../README.md). For `renv.lock`, we installed these specific libraries:

```bash
Rscript -e "renv::install(c('dplyr', 'tidyr', 'readr', 'ggplot2', 'patchwork', 'scales', 'curl'))"
```
