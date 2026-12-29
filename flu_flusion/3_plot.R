# Plot one reference date's forecasts: the hosp components and the UMass-flusion submission, plus the ED-visit
# forecast. Writes two PDFs to output/plots/, each with one page per target:
#   <ref_date>-UMass-flusion.pdf                     forecasts over the last 12 weeks of data
#   <ref_date>-UMass-flusion_with_past_seasons.pdf   forecasts over this season, with past seasons overlaid
# Observed data is the newest version of the FluSight hub's target data. For a live run it is the data the forecast was
# made from; for an older reference date it includes later revisions.
# Usage (after main.py has run the models and 2_flusion_ensemble.R for the date): Rscript 3_plot.R 2026-12-12

library(dplyr)
library(ggplot2)
library(hubVis)

args <- commandArgs(trailingOnly = TRUE)
ref_date <- as.Date(args[1])

hub_url <- "https://raw.githubusercontent.com/cdcepi/FluSight-forecast-hub/main"
locations <- read.csv(file.path(hub_url, "auxiliary-data", "locations.csv"), colClasses = c(location = "character")) |>
  select(location, location_name)

read_output <- function(dir, model_id) {
  read.csv(
    file.path(dir, model_id, paste0(ref_date, "-", model_id, ".csv")),
    colClasses = c(location = "character")
  ) |>
    mutate(model_id = model_id)
}

components_dir <- "intermediate-output/model-output"
# the GBQR component is gbqr_3src_spatial for states and gbqr_3src for the US, as in 2_flusion_ensemble.R
gbqr <- bind_rows(
  read_output(components_dir, "UMass-gbqr_3src_spatial") |> filter(location != "US"),
  read_output(components_dir, "UMass-gbqr_3src") |> filter(location == "US")
) |>
  mutate(model_id = "UMass-gbqr_3src_spatial (US: gbqr_3src)")
ar <- read_output(components_dir, "UMass-AR6_fP_tP_cal_xm1_slsp_shared")
flusion <- read_output("output/model-output", "UMass-flusion")

# ED visits come from gbqr_4src_nssp alone, so the submission is the only model for that target
forecasts <- bind_rows(gbqr, ar, flusion) |>
  mutate(target_end_date = as.Date(target_end_date)) |>
  left_join(locations, by = "location")

# observed data, from the hub's versioned target data. Each as_of date is one version of the data. The newest version
# is the current data
time_series_file <- tempfile(fileext = ".parquet")
download.file(file.path(hub_url, "target-data", "time-series.parquet"), time_series_file, mode = "wb", quiet = TRUE)
time_series <- arrow::read_parquet(time_series_file) |>
  mutate(as_of = as.Date(as_of), date = as.Date(target_end_date)) |>
  filter(!is.na(observation)) |>
  select(as_of, target, date, location, observation) |>
  inner_join(locations, by = "location")

# draw layers below the plot's existing layers
add_below <- function(p, layers) {
  p$layers <- c(layers, p$layers)
  p
}

# hubVis draws the forecasts only; the current data is added in black below them
plot_target <- function(target_name, current_data, data_start) {
  p <- plot_step_ahead_model_output(
    forecasts |> filter(target == target_name) |> hubUtils::as_model_out_tbl(),
    NULL,
    plot_target = FALSE,
    x_col_name = "target_end_date",
    intervals = c(0.5, 0.8, 0.95),
    facet = "location_name",
    facet_scales = "free_y",
    facet_nrow = 14,
    use_median_as_point = TRUE,
    interactive = FALSE,
    show_plot = FALSE
  )
  current_data <- current_data |> filter(date >= data_start, date <= ref_date + 6 * 7)
  add_below(p, list(
    geom_line(data = current_data, mapping = aes(x = date, y = observation), color = "black", inherit.aes = FALSE),
    geom_point(data = current_data, mapping = aes(x = date, y = observation), color = "black", inherit.aes = FALSE)
  )) +
    ggtitle(paste0(target_name, ", reference date ", ref_date))
}

# earlier versions: the n_versions newest versions on or before ref_date, other than the current data. Each is drawn as
# a gray line, with a point at its newest week (that week's initial report), so comparing the points with the current
# data shows how much initial reports were revised
n_versions <- 6
add_versions <- function(p, target_data, data_start) {
  version_dates <- sort(unique(target_data$as_of[target_data$as_of <= ref_date &
                                                   target_data$as_of < max(target_data$as_of)]), decreasing = TRUE)
  version_dates <- head(version_dates, n_versions)
  versions <- target_data |> filter(as_of %in% version_dates, date >= data_start)
  initial <- versions |> group_by(as_of, location) |> filter(date == max(date)) |> ungroup()
  add_below(p, list(
    geom_line(data = versions, mapping = aes(x = date, y = observation, group = as_of),
              color = "grey70", linewidth = 0.3, inherit.aes = FALSE),
    geom_point(data = initial, mapping = aes(x = date, y = observation),
               color = "grey60", size = 0.8, inherit.aes = FALSE)
  )) +
    labs(caption = paste0("Gray: data as reported on ", paste(format(sort(version_dates), "%m-%d"), collapse = ", "),
                          "; points mark each version's newest week (its initial report).")) +
    theme_bw()
}

# past seasons, Sep 1 to Jun 15, shifted forward to this season's dates. This season starts on the Sep 1 on or before
# ref_date
season_year <- as.integer(format(ref_date, "%Y")) - (as.integer(format(ref_date, "%m")) < 9)
past_seasons <- data.frame(start_year = (season_year - 4):(season_year - 1)) |>
  mutate(
    label = paste0(start_year, "-", substr(start_year + 1, 3, 4)),
    color = c("lightgrey", "grey", "darkgrey", "#969696")
  )

add_past_seasons <- function(p, target_data) {
  for (i in seq_len(nrow(past_seasons))) {
    s <- past_seasons[i, ]
    season_data <- target_data |>
      filter(
        date >= as.Date(paste0(s$start_year, "-09-01")),
        date <= as.Date(paste0(s$start_year + 1, "-06-15"))
      ) |>
      mutate(date = date + (season_year - s$start_year) * 365, season = s$label)
    p <- p +
      geom_line(data = season_data, mapping = aes(x = date, y = observation, linetype = season), color = s$color)
  }
  p +
    scale_linetype_manual(name = "Past Season", values = setNames(rep("solid", nrow(past_seasons)), past_seasons$label)) +
    theme_bw()
}

recent_plots <- list()
season_plots <- list()
for (target_name in c("wk inc flu hosp", "wk inc flu prop ed visits")) {
  if (!any(forecasts$target == target_name)) {
    message(ref_date, ": no ", target_name, " forecasts; skipping")
    next
  }
  target_data <- time_series |> filter(target == target_name)
  current_data <- target_data |> filter(as_of == max(as_of))
  recent_start <- ref_date - 12 * 7
  recent_plots[[target_name]] <- add_versions(plot_target(target_name, current_data, recent_start), target_data,
                                              recent_start)
  season_plots[[target_name]] <- add_past_seasons(
    plot_target(target_name, current_data, as.Date(paste0(season_year, "-09-01"))),
    current_data
  )
}

dir.create("output/plots", recursive = TRUE, showWarnings = FALSE)
write_pdf <- function(plots, suffix) {
  path <- file.path("output/plots", paste0(ref_date, "-UMass-flusion", suffix, ".pdf"))
  pdf(path, width = 12, height = 30)
  for (p in plots) print(p)
  dev.off()
  message("Saved ", path)
}
write_pdf(recent_plots, "")
write_pdf(season_plots, "_with_past_seasons")
