"""
UMass-flusion: FluSight forecasts of weekly flu hospital admissions and the proportion of ED visits due to flu. Runs the
component models, then 2_flusion_ensemble.R and 3_plot.R. README.md describes the components.
"""

import datetime
import subprocess
import traceback
from pathlib import Path

import click
from dateutil import relativedelta
from iddata.enums import Disease
from idmodels.config import (
    GBQRModelConfig,
    PoolingStrategy,
    PowerTransform,
    RunConfig,
    SARIXFourierModelConfig,
    SourceType,
)
from idmodels.gbqr import GBQRModel
from idmodels.sarix import SARIXFourierModel

_STATES = ["01", "02", "04", "05", "06", "08", "09", "10", "11", "12", "13", "15", "16", "17", "18", "19", "20", "21",
           "22", "23", "24", "25", "26", "27", "28", "29", "30", "31", "32", "33", "34", "35", "36", "37", "38", "39",
           "40", "41", "42", "44", "45", "46", "47", "48", "49", "50", "51", "53", "54", "55", "56", "72"]

_Q_LEVELS = [0.01, 0.025, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50, 0.55, 0.60, 0.65, 0.70, 0.75,
             0.80, 0.85, 0.90, 0.95, 0.975, 0.99]

_Q_LABELS = ["0.01", "0.025", "0.05", "0.1", "0.15", "0.2", "0.25", "0.3", "0.35", "0.4", "0.45", "0.5", "0.55", "0.6",
             "0.65", "0.7", "0.75", "0.8", "0.85", "0.9", "0.95", "0.975", "0.99"]

_SHORT_Q_LEVELS = [0.025, 0.1, 0.25, 0.5, 0.75, 0.9, 0.975]
_SHORT_Q_LABELS = ["0.025", "0.1", "0.25", "0.5", "0.75", "0.9", "0.975"]

_INTERMEDIATE_OUTPUT_ROOT = Path("intermediate-output/model-output")


def _run_config(reference_date: datetime.date, states: list[str], short_run: bool) -> RunConfig:
    # drop_incomplete_locations drops a location whose main source is missing the newest week. The hospitalization
    # components use the same main source (NHSN), so they drop the same locations, and 2_flusion_ensemble.R never
    # averages one component alone. max_data_lag_weeks (default 1) makes a run fail if the main source's newest week
    # is older than the week before reference_date
    return RunConfig(
        disease=Disease.FLU,
        ref_date=reference_date,
        output_root=_INTERMEDIATE_OUTPUT_ROOT,
        artifact_store_root=None,
        max_horizon=4,
        states=states,
        hsas=[],
        q_levels=_SHORT_Q_LEVELS if short_run else _Q_LEVELS,
        q_labels=_SHORT_Q_LABELS if short_run else _Q_LABELS,
        drop_incomplete_locations=True)


# _gbqr_config and _ar_config also set values that equal idmodels' defaults, so a change to a default doesn't change
# the models
def _gbqr_config(model_name: str, main_source: SourceType, supplementary_sources: list[SourceType], short_run: bool,
                 **kwargs) -> GBQRModelConfig:
    return GBQRModelConfig(
        model_name=model_name,
        main_source=main_source,
        supplementary_sources=supplementary_sources,
        fit_locations_separately=False,
        power_transform=PowerTransform.FOURTH_ROOT,
        incl_level_feats=True,
        num_bags=10 if short_run else 100,
        bag_frac_samples=0.7,
        reporting_adj=False,
        save_feat_importance=False,
        **kwargs)


def _ar_config(short_run: bool) -> SARIXFourierModelConfig:
    # innovation sd at week t is sigma * softplus(a + b * z) / softplus(a), where z is the previous week's level minus
    # the location's mean (see SARIXModelConfig.sigma_level). Posterior predictive draws above draw_cap_multiple times a
    # location's largest value in the fit window are capped
    num_mcmc = 200 if short_run else 2000
    return SARIXFourierModelConfig(
        model_name="AR6_fP_tP_cal_xm1_slsp_shared",
        main_source=SourceType.NHSN,
        fit_locations_separately=False,
        power_transform=PowerTransform.FOURTH_ROOT,
        p=6,
        P=0,
        d=0,
        D=0,
        season_period=1,
        theta_pooling=PoolingStrategy.SHARED,
        sigma_pooling=PoolingStrategy.UNSHARED,
        x=[],
        num_warmup=num_mcmc,
        num_samples=num_mcmc,
        num_chains=1,
        fourier_K=2,
        fourier_pooling=PoolingStrategy.SHARED,
        calendar_holidays=["christmas-1", "christmas", "new_year"],
        calendar_pooling=PoolingStrategy.SHARED,
        calendar_effect_sd_prior_scale=0.25,
        calendar_effect_mu_prior_scale=0.5,
        sigma_level=True,
        sigma_level_pooling=PoolingStrategy.SHARED,
        draw_cap_multiple=5.0)


@click.command()
@click.option("--today_date", type=str, required=False, help="Date to use as effective model run date (YYYY-MM-DD)")
@click.option("--short_run", is_flag=True, help="Run with reduced parameters for faster testing")
def main(today_date: str | None = None, short_run: bool = False):
    """Generate flu predictions from the flusion ensemble and plot them."""
    try:
        today_date = datetime.date.fromisoformat(today_date)
    except (TypeError, ValueError):  # if today_date is None or a bad format
        today_date = datetime.date.today()
    reference_date = today_date + relativedelta.relativedelta(weekday=5)

    ar_config = _ar_config(short_run)
    gbqr_spatial_config = _gbqr_config(
        "gbqr_3src_spatial", SourceType.NHSN, [SourceType.FLUSURVNET, SourceType.ILINET], short_run,
        use_directional_waves=True,
        wave_directions=["N", "NE", "E", "SE", "S", "SW", "W", "NW"],
        wave_temporal_lags=[1, 2],
        wave_max_distance_km=1500.0,
        wave_include_velocity=True,
        wave_include_aggregate=True)
    gbqr_us_config = _gbqr_config("gbqr_3src", SourceType.NHSN, [SourceType.FLUSURVNET, SourceType.ILINET], short_run)
    nssp_config = _gbqr_config(
        "gbqr_4src_nssp", SourceType.NSSP, [SourceType.NHSN, SourceType.ILINET, SourceType.FLUSURVNET], short_run)

    # remove this date's component outputs from an earlier run (e.g. a --short_run, or an nssp run that fails this
    # time), so the ensemble step only sees what this run produces
    for config in [ar_config, gbqr_spatial_config, gbqr_us_config, nssp_config]:
        model_id = f"UMass-{config.model_name}"
        (_INTERMEDIATE_OUTPUT_ROOT / model_id / f"{reference_date}-{model_id}.csv").unlink(missing_ok=True)

    ar_model = SARIXFourierModel(ar_config)
    ar_model.run(_run_config(reference_date, ["US"] + _STATES, short_run))
    if ar_model.sarix_fit.num_divergences > 0:
        print(f"SLACK WARNING: {ar_model.sarix_fit.num_divergences} divergent transitions ({ar_config.model_name})",
              flush=True)
    GBQRModel(gbqr_spatial_config).run(_run_config(reference_date, _STATES, short_run))
    # gbqr_3src is fit to all locations pooled, not to the US alone, because the pooled fit is what was validated and
    # fitting the US alone would give a different forecast. Only its US forecast is used
    GBQRModel(gbqr_us_config).run(_run_config(reference_date, ["US"] + _STATES, short_run))

    try:
        GBQRModel(nssp_config).run(_run_config(reference_date, ["US"] + _STATES, short_run))
    except Exception:  # noqa: BLE001 (any failure falls back to a hospitalizations-only submission)
        traceback.print_exc()
        # run.sh posts lines starting with "SLACK WARNING:" to slack
        print("SLACK WARNING: gbqr_4src_nssp failed; the submission has hospitalizations only", flush=True)

    subprocess.run(["Rscript", "2_flusion_ensemble.R", str(reference_date)], check=True)
    subprocess.run(["Rscript", "3_plot.R", str(reference_date)], check=True)


if __name__ == "__main__":
    main()
