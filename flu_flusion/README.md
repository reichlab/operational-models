# Flusion model for influenza

UMass-flusion forecasts two FluSight targets:

- `wk inc flu hosp`: an equally weighted quantile average of GBQR and an AR model.
  - GBQR is `gbqr_3src_spatial` (NHSN with FluSurv-NET and ILINet, plus directional wave features: distance-weighted
    averages of neighboring states' incidence within 1500 km, by compass direction) for states. Its wave features are
    state-level only, so the US uses `gbqr_3src`, the same model without them.
  - The AR model is `AR6_fP_tP_cal_xm1_slsp_shared`: AR(6) with Fourier seasonality, holiday effects for the week
    before Christmas week and the Christmas and New Year's weeks, and an innovation sd that depends on the previous
    week's level. Draws above 5 times a location's largest value in the fit window are capped. In the name, `fP` and
    `tP` mean the Fourier terms and AR coefficients are pooled across locations, `cal_xm1` is the holiday set (`xm1`:
    the week before Christmas week), and `slsp_shared` means the sd depends on the level through a softplus link, with
    that dependence shared across locations.
- `wk inc flu prop ed visits`: `gbqr_4src_nssp` alone. If it fails (for example, because NSSP's newest week is
  missing), the submission has hospitalizations only.

`run.sh` posts these warnings to Slack: capped or dropped AR draws, divergent transitions in the AR fit, and a
`gbqr_4src_nssp` failure. `main.py` prints the last two as lines starting with `SLACK WARNING:`, which `run.sh` posts.

These models were developed and validated in reichlab/forecast-sandbox-2025-2026 (`src/gbqr_3src_spatial_ar6xm1`).

The AR model needs reichlab/idmodels PR 49, which `requirements.in` pins by its merge commit. That commit pins sarix
to the head of reichlab/sarix PR 19, which is not merged yet; update the idmodels pin once idmodels pins a merged sarix.

# To run locally without Docker

To test this out locally, run the following with `flu_flusion` as your working directory. This uses [uv](https://docs.astral.sh/uv/) to create a Python 3.12 virtual environment.

```bash
uv venv --python 3.12 --seed .venv
source .venv/bin/activate
python -m pip install -r requirements.txt

python main.py --today_date=2026-12-19 --short_run
```

This should result in a model output file and two PDFs of plots under `flu_flusion/output`. The component models' outputs are under `flu_flusion/intermediate-output/model-output`. These can be ignored for now; at some point, we would like to commit those to a different repository.

# requirements.txt and renv.lock details

`requirements.txt` and `renv.lock` were generated according to [README.md](../README.md). For `renv.lock`, we installed these specific libraries:

```bash
Rscript -e "renv::install(c('dplyr'))"
Rscript -e "renv::install('arrow')"
Rscript -e "renv::install('reichlab/zoltr')"
Rscript -e "renv::install('hubverse-org/hubData@*release')"
Rscript -e "renv::install('hubverse-org/hubVis@*release')"
Rscript -e "renv::install('hubverse-org/hubEnsembles@*release')"
Rscript -e "renv::install('reichlab/covidData')"
Rscript -e "renv::install('reichlab/idforecastutils')"  # NB: installs dev versions of above
```
