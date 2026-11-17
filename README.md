# LIM_FireSevModels

Empirical models of **wildfire severity** in Alberta and Saskatchewan boreal forests (and a few montane forests) using fire, vegetation, topography, and weather covariates. This was a side project of the *Landscapes in Motion* project (Foothills Research Institute) aimed at developing empirical approaches to
parameterise wildfire severity in a simulation context. For the mechanistic lanscape simulation
modelling project see: [`LIM_PBH`](https://github.com/CeresBarros/LIM_PBH).

## Scope

Analyses cover:

- Exploratory analysis of fire severity data (`analyses/DAfires_expAnalyses.Rmd`)
- Gradient-boosted tree models of fire severity via **extreme gradient boosting** (XGBoost) 
and **Gaussian process tree gradient boosting** (GPBoost)
  (`analyses/DAfires_sevModelsBoost.Rmd`)
- Zero-one-inflated beta regression models via **GAMLSS**
  (`analyses/DAfires_sevModelsGAMLSS_ngbAvg.Rmd`)
- Fire-database processing (CNFD, provincial fire inventories)
- Data preparation utilities in `analyses/R_tools/`

## Repository layout

```
analyses/
├── DAfires_expAnalyses.Rmd            # exploratory analyses
├── DAfires_collinearityCheck.Rmd      # collinearity screening of candidate predictors
├── DAfires_dataDictionary.Rmd         # data dictionary of the modelling table
├── DAfires_sevModelsGAMLSS_ngbAvg.Rmd # GAMLSS severity models (current)
├── DAfires_sevModelsBoost.Rmd         # XGBoost (and abandoned GPBoost) severity models
├── Fires_CNFD.Rmd / .R                # CNFD fire database prep
├── FiresDA_FMAs.R                     # fires × Forest Management Areas
├── FI2CASFRI_checkerrors.R            # CASFRI cross-check
├── plot_validationDesign.R            # methods figure (validation design)
├── R_tools/                           # analysis helpers: data prep, model config, data assembly
├── templates/                         # Word reference doc and render helpers
├── Figs/                              # current figures (gitignored)
├── outputs/                           # current model outputs (gitignored)
│   ├── gamlss/                        #   fitted models, summaries, CV results; figs/, cache/
│   ├── xgboost/                       #   same, for XGBoost (when re-activated)
│   └── holdout/                       #   final holdout predictions and metrics
├── cacheNEW/                          # reproducible cache of data objects (gitignored; to be renamed cache/)
├── fireDataJoins/, FireEvents/, firesInFMAs/  # data-prep intermediates (gitignored)
└── archived/                          # legacy scripts and outputs; mirrors analyses/
    ├── *.Rmd, *.R                     #   superseded analyses (paths point inside archived/)
    ├── *.rds, *.RData, *.txt, *.tif   #   legacy model objects and summaries
    ├── Figs/                          #   legacy figures (incl. those cited in the current manuscript draft)
    └── cache/                         #   legacy reproducible cache
R/R_tools/                             # general helper functions (sourced by the Rmds)
manuscript/                            # Quarto manuscript (Elsevier format)
0_dataPrep_projections.R               # reproject Alberta fire shapefiles (David Andison's data)
data/                                  # small reference data + CHECKSUMS; large inputs gitignored
packages/                              # library path for host R (contents gitignored)
LIM_FireSevModels.Rproj
```

All scripts use paths relative to the repository root. Knit Rmds from the root,
e.g. `rmarkdown::render("analyses/<file>.Rmd", knit_root_dir = getwd())`.

`analyses/archived/` keeps superseded scripts and their outputs for reference.
It mirrors the structure of `analyses/`: scripts and model outputs at its top level,
figures in `archived/Figs/`, and the old cache in `archived/cache/`. Archived
scripts read and write only inside `archived/`; nothing active depends on it,
except for the interim manuscript figures and one legacy model object read by
`DAfires_sevModelsGAMLSS_ngbAvg.Rmd` until it is replaced.

## Getting started

1. Clone the repository.

```bash
git clone git@github.com:CeresBarros/LIM_FireSevModels.git
```

2. Provide a local `.Rprofile` / `.Renviron` if you need custom paths or credentials.

`.Rprofile` (not tracked) is expected to set a project-local
library path under `packages/<platform>/<R version>/` and add the
`predictiveecology.r-universe.dev` repo, e.g.:

```r
options(repos = c(
  CRAN = "https://cran.rstudio.com",
  PE   = "https://predictiveecology.r-universe.dev/"
))
```

`.Renviron` should set your personal GitHub PAT.

R version 4.6 is the current development target.

3. Open `LIM_FireSevModels.Rproj` in Positron or RStudio.

4. Install dependencies (see the top of each `.Rmd` for its package list and automated package installation).

5. If starting from raw fire shapefiles, run `0_dataPrep_projections.R` first;
   otherwise begin with the relevant `analyses/*.Rmd` document.

## Provenance

This repository was derived from the `xgboost` branch of the original
[`LandscapesInMotion`](https://github.com/CeresBarros/LandscapesInMotion) repository
in July 2026, preserving history for the empirical-modelling paths.

## Disclaimer

Portions of this README and repository documentation were drafted with the
assistance of Anthropic's Claude.All AI-assisted output was reviewed and edited by the
authors, who remain responsible for the contents of this repository.
