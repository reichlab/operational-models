library(dplyr)
library(hubData)
library(hubEnsembles)


args <- commandArgs(trailingOnly = TRUE)
ref_date <- as.Date(args[1])

hub_con <- hubData::connect_model_output(
  "intermediate-output/model-output",
  schema = arrow::schema(location = arrow::utf8())
)

collect_models <- function(model_ids) {
  hub_con |>
    filter(reference_date == ref_date, model_id %in% model_ids, horizon >= 0) |>
    collect_hub()
}

# --- wk inc flu hosp: gbqr_3src_spatial (gbqr_3src for the US) + AR ---
# gbqr_3src_spatial has no US forecasts (its directional wave features are state-level only), so the US average uses
# gbqr_3src instead
hosp_ar <- "UMass-AR6_fP_tP_cal_xm1_slsp_shared"
hosp_dat <- bind_rows(
  collect_models(c("UMass-gbqr_3src_spatial", hosp_ar)) |> filter(location != "US"),
  collect_models(c("UMass-gbqr_3src", hosp_ar)) |> filter(location == "US")
)

# every location must have a forecast from both of its components
n_models <- hosp_dat |> distinct(location, model_id) |> count(location)
if (any(n_models$n != 2)) {
  stop(ref_date, ": hosp locations without both components: ",
       paste(n_models$location[n_models$n != 2], collapse = ", "))
}

hosp_ens <- hosp_dat |>
  simple_ensemble(model_id = "UMass-flusion")

# --- wk inc flu prop ed visits: gbqr_4src_nssp alone ---
# missing when gbqr_4src_nssp failed, in which case the submission has hospitalizations only (README.md says how this
# is reported to Slack)
nssp_dat <- collect_models("UMass-gbqr_4src_nssp")

# a submission file should omit a location rather than include NA values
na_locations <- sort(unique(nssp_dat$location[is.na(nssp_dat$value)]))
if (length(na_locations) > 0) {
  message(ref_date, ": dropping ED-visit location(s) with NA values: ", paste(na_locations, collapse = ", "))
  nssp_dat <- nssp_dat |> filter(!location %in% na_locations)
}

model_out_tbl <- bind_rows(hosp_ens, nssp_dat)

# save
output_dir <- "output/model-output/UMass-flusion"
if (!dir.exists(output_dir)) {
  dir.create(output_dir, recursive = TRUE)
}

utils::write.csv(
  model_out_tbl |>
    dplyr::mutate(output_type_id = as.character(output_type_id)) |>
    dplyr::select(-model_id),
  file = file.path(
    output_dir,
    paste0(ref_date, "-UMass-flusion.csv")
  ),
  row.names = FALSE
)
