#' Prepare and join the David Andison ABSK fire data for statistical analyses
#'
#' Loads, cleans and joins the post-fire severity, pre-fire vegetation
#' (converted to the CASFRI standard), topography and fire-weather datasets for
#' the Alberta and Saskatchewan fires, returning a single per-pixel
#' `data.table`. Most heavy steps are wrapped in [reproducible::Cache()].
#'
#' @param fireDataPath character. Folder path to the fire-severity data.
#' @param vegDataPath character. Folder path to the pre-fire vegetation data.
#' @param topoDataPath character. Folder path to the topography data.
#' @param weatherDataPath character. Folder path to the fire-weather data.
#' @param resolution numeric. Rasterization resolution in metres, passed to
#'   [joinSevVegTopoWeatherData()]. Defaults to 20.
#' @param doCache logical. Controls all caching. Defaults to `TRUE`.
#' @param bindAllFires logical. Whether the all-fire data binding should be
#'   repeated. Defaults to `FALSE`.
#'
#' @return a `data.table` of the joined severity/vegetation/topography/weather
#'   data, with ecoregion attributes.
#' @author Ceres Barros
#' @seealso [dataPrepWrapper()], [cleanAndBindFireData()]
ABSKfires_DataPrep <- function(
    fireDataPath = "data/fires_Dave/fireSev",
    vegDataPath = "data/fires_Dave/prefireVeg",
    topoDataPath = "data/fires_Dave/DEM/Grid30Intersect",
    weatherDataPath = "data/fires_Dave/fireWeather",
    resolution = 20,
    doCache = TRUE,
    bindAllFires = FALSE
) {
  ## checks
  if (
    is.null(fireDataPath) |
    is.null(vegDataPath) |
    is.null(weatherDataPath) |
    is.null(topoDataPath)
  ) {
    stop(
      "Missing one of fireDataPath, vegDataPath, weatherDataPath, topoDataPath"
    )
  }

  ## -------------------------------------------------
  ## LOAD DATA ---------------------------------------

  ## POST-FIRE DATA ----
  firesABSK <- Cache(
    cleanAndBindFireData,
    files = c(
      "albertafires1_postfire",
      "albertafires2_postfire",
      "saskatchewanfires_postfire"
    ),
    fireDataPath = fireDataPath,
    userTags = "allFireData",
    useCache = doCache,
    cacheId = "d192af23e783f4ce"
  )

  ## DEFINE FIRE EVENTS ----
  ## Use Alberta 1 post fire data only for now, as severity classes on other datasets and not yet comparable.
  ABSK_fireEvents <- Cache(
    defineFireEvents,
    sfObj = firesABSK,
    fireNAMES = "FIRE_NAME",
    # fireVARS = c("FIRE_ID", "FIRE_YEAR", "SEV_CLASS"),   ## this makes the output object huge
    buff.dist = 200L,
    PLOT = FALSE,
    SAVE = FALSE,
    outputDIR = "analyses/FireEvents",
    fileNAME = "Andison_ABSK_fireEvents",
    overwrite = TRUE,
    userTags = "dataTreat_fireEvents",
    omitArgs = c("PLOT", "SAVE", "outputDIR", "fileNAME", "overwrite", "userTags"),
    useCache = doCache,
    cacheId = "7e545707ee8b59d1"
  )

  ## remove empty geometries (e.g. if nor inner residuals exist, empty geometries are produced)
  ABSK_fireEvents <- ABSK_fireEvents[!is.na(st_dimension(ABSK_fireEvents)), ]

  ## validategeometries if need be
  cacheExtra <- CacheDigest(ABSK_fireEvents)
  ABSK_fireEvents <- Cache(
    validateGeomsSf,
    sfObj = ABSK_fireEvents,
    dim = cacheExtra,
    userTags = "validABSK_fireEvents",
    omitArgs = c("sfObj"),
    useCache = doCache,
    cacheId = "994d71caadff7d85"
  )

  ## ADD SEVERITY IN DISTURBED PATCHES
  ## using a left join that will add severity polys within the disturbed patch (all should be added)
  ## (doing it in defineFireEvents seems to produce an overly large polygon)
  ABSK_fireEvents.dt <- data.table(st_set_geometry(ABSK_fireEvents, NULL))
  firesABSK.dt <- data.table(st_set_geometry(firesABSK, NULL))
  firesABSK.dt$P_ID <- 1:nrow(firesABSK.dt) ## keep track of row order to add geometries later

  ABSK_distPatchSev.dt <- firesABSK.dt[
    ABSK_fireEvents.dt[PatchType == "disturbedPatch", ],
    on = "FIRE_NAME"
  ]
  ABSK_distPatchSev.dt <- ABSK_distPatchSev.dt[order(P_ID)]
  ABSK_fireEventsSev <- st_set_geometry(
    ABSK_distPatchSev.dt,
    st_geometry(firesABSK)
  )

  ## add residuals
  ABSK_fireEventsSev.dt <- data.table(st_set_geometry(ABSK_fireEventsSev, NULL))
  ABSK_fireEventsResids.dt <- as.data.table(ABSK_fireEvents[
    grepl("Resids", ABSK_fireEvents$PatchType),
  ])

  ## add missing columns to resids and set severity to 0
  setkey(ABSK_fireEventsSev.dt, FIRE_NAME)
  setkey(ABSK_fireEventsResids.dt, FIRE_NAME)
  ABSK_fireEventsResids.dt <- unique(ABSK_fireEventsSev.dt[, .(
    FIRE_NAME,
    FIRE_YEAR,
    Province
  )])[ABSK_fireEventsResids.dt]
  ABSK_fireEventsResids.dt[, `:=`(SEV_CLASS = 0, SEV_CONT = 0)]

  ## match column names (P_IDs will be updated)
  ABSK_fireEventsSev$P_ID <- NULL
  setcolorder(ABSK_fireEventsResids.dt, names(ABSK_fireEventsSev))

  ## make sf object, convert any multipolygon to a polygon and bind
  ABSK_fireEventsResids <- st_as_sf(ABSK_fireEventsResids.dt)
  ABSK_fireEventsSev <- st_cast(ABSK_fireEventsSev, "MULTIPOLYGON") %>%
    st_cast("POLYGON")
  ABSK_fireEventsResids <- st_cast(ABSK_fireEventsResids, "MULTIPOLYGON") %>%
    st_cast("POLYGON")

  ABSK_fireEventsSev <- rbind(ABSK_fireEventsSev, ABSK_fireEventsResids)

  ## PRE-FIRE VEGETATION DATA ----
  files = c(
    "albertafires1_prefire",
    "albertafires2_prefire",
    "saskatchewanfires_prefire"
  )

  for (x in files) {
    suppressWarnings(
      eval(parse(
        text = paste0(
          x,
          " <- st_read(file.path(vegDataPath",
          ", paste0('",
          x,
          "', '.shp')))"
        )
      ))
    )
  }

  ## add a polygon ID column for each dataset
  ## IDs in the data cannot be trusted as they are repeated/missing across polygons with different data.
  albertafires1_prefire$P_ID <- 1:nrow(albertafires1_prefire[,, drop = TRUE])
  albertafires2_prefire$P_ID <- 1:nrow(albertafires2_prefire[,, drop = TRUE])
  saskatchewanfires_prefire$P_ID <- 1:nrow(saskatchewanfires_prefire[,, drop = TRUE])

  ## MELT CHANGE NAMES AND REMOVE UNWANTED VARIABLES
  ## Alberta - melting comes after renaming
  albertafires1_prefire <- renameCleanSfFields(
    sfObj = albertafires1_prefire,
    namesTable = read.table(
      "data/VegInventories/alberta1Prefire_AVI_varCorresp.txt",
      header = TRUE
    )
  )
  albertafires2_prefire <- renameCleanSfFields(
    sfObj = albertafires2_prefire,
    namesTable = read.table(
      "data/VegInventories/alberta2Prefire_AVI_varCorresp.txt",
      header = TRUE
    )
  )

  ABinvs <- grep("alberta.*_prefire$", ls(), value = TRUE)

  allVars <- c(
    "ANTH_NON",
    "ANTH_VEG",
    "DATA",
    "DATA_YR",
    "DENSITY",
    "HEIGHT",
    "INITIALS",
    "MOD1",
    "MOD1_EXT",
    "MOD1_YR",
    "MOD2",
    "MOD2_EXT",
    "MOD2_YR",
    "MOIST_REG",
    "NAT_NON",
    "NFL_PER",
    "NFL",
    "ORIGIN",
    "SP1_PER",
    "SP1",
    "SP2_PER",
    "SP2",
    "SP3_PER",
    "SP3",
    "SP4_PER",
    "SP4",
    "SP5_PER",
    "SP5",
    "STRUC",
    "STRUC_VAL",
    "TPR"
  )
  allVars <- c(allVars, paste0("U", allVars))

  cacheExtra <- CacheDigest(albertafires1_prefire)
  albertafires1_prefireMelt <- Cache(
    meltPreFireABInv,
    inv = albertafires1_prefire,
    invName = "albertafires1_prefire",
    allVars = allVars,
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "meltABprefire_1",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "a77d6b8f70c5364e"
  )

  cacheExtra <- CacheDigest(albertafires2_prefire)
  albertafires2_prefireMelt <- Cache(
    meltPreFireABInv,
    inv = albertafires2_prefire,
    invName = "albertafires2_prefire",
    allVars = allVars,
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "meltABprefire_2",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "83d768c92626bea4"
  )

  ## Saskatchewan - melting has to come before renaming
  ## note: for SK these names are not the same as the names accepted by CASFRI,
  ##    because CASFRI is not using the "official" field names
  cacheExtra <- CacheDigest(saskatchewanfires_prefire)
  saskatchewanfires_prefireMelt <- Cache(
    meltPreFireSKInv,
    inv = saskatchewanfires_prefire,
    invName = "saskatchewanfires_prefire",
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "meltSKprefire",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "6216a0950163f63b"
  )

  saskatchewanfires_prefireMelt <- renameCleanSfFields(
    sfObj = saskatchewanfires_prefireMelt,
    namesTable = read.table(
      "data/VegInventories/saskatchewanPrefire_SFVI_varCorresp.txt",
      header = TRUE
    )
  )
  ## TROUBLESHOOTING SK INVENTORY DATA MISMATCHES
  ## TYPE, CSG and PFT columns are a mess
  ## CSG an PFT  columns have classes that belong to TYPE and NA's do not match
  ## AQUATIC_CLASS also has info not contained in TYPE
  ## NVSL/LUC have no info and there is no Non Productive column (which CASFRI uses).
  ## TYPE can be used instead of Non Productive for most things, but NVSL should have water info
  tempDT <- as.data.table(as.data.frame(saskatchewanfires_prefireMelt))
  cols <- c("TYPE", "CSG", "PFT")
  tempDT <- tempDT[, (cols) := lapply(.SD, as.character), .SDcols = cols]

  ## add watter class where missing
  tempDT[,
         TYPE := addWaterInfo(AQUATIC_CLASS, TYPE, CSG, PFT),
         by = 1:nrow(tempDT)
  ]
  tempDT[TYPE %in% "WAT", NVSL := "WA"]

  ## note that one polygon has TYPE/CSG/PFT = NFA (after checking AQUATIC info) and no veg info - will have to be ignored
  tempDT[,
         c("TYPE", "CSG", "PFT") := correctCSGPFTTYPE(
           LAYER,
           TYPE,
           CSG,
           PFT,
           SP1_COVER,
           SMR
         ),
         by = P_ID
  ]

  ## back to sf object
  saskatchewanfires_prefireMelt <- st_as_sf(as.data.frame(tempDT))
  rm(tempDT, cols)
  amc::.gc()

  ## AVI AND SFVI TO CASFRI
  tablesDir <- "data/VegInventories/CASFRIConvTables.xlsx"
  cacheExtra <- CacheDigest(albertafires1_prefireMelt)
  albertafires1_prefireMeltCASFRI <- Cache(
    ABToCASFRI,
    inv = albertafires1_prefireMelt,
    tablesDir = tablesDir,
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "AB2CASFRI_1",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "04dde0226357e1cb"
  )

  cacheExtra <- CacheDigest(albertafires2_prefireMelt)
  albertafires2_prefireMeltCASFRI <- Cache(
    ABToCASFRI,
    inv = albertafires2_prefireMelt,
    tablesDir = tablesDir,
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "AB2CASFRI_2",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "a77b753733826bf0"
  )

  cacheExtra <- CacheDigest(saskatchewanfires_prefireMelt)
  saskatchewanfires_prefireMeltCASFRI <- Cache(
    SKToCASFRI,
    inv = saskatchewanfires_prefireMelt,
    tablesDir = tablesDir,
    folder = vegDataPath,
    dim = cacheExtra,
    userTags = "SK2CASFRI_1",
    useCache = doCache,
    omitArgs = c("inv"),
    cacheId = "176af61b1d9e761e"
  )

  ## the following was commented out as of Feb 2026, since CASFRI standar has no "WA" water class and replaces all SK "WA" with "LA"
  ## change LA (lakes) to  water, since Dave's data is not clear about the type of water bodies in SK
  # saskatchewanfires_prefireMeltCASFRI$NATURALLY_NON_VEG[saskatchewanfires_prefireMeltCASFRI$NATURALLY_NON_VEG %in% "LA"] <- "WA"

  ## rbind pre-fire data
  cols <- names(albertafires1_prefireMeltCASFRI)
  albertafires2_prefireMeltCASFRI <- albertafires2_prefireMeltCASFRI[, cols]
  saskatchewanfires_prefireMeltCASFRI <- saskatchewanfires_prefireMeltCASFRI[, cols]

  allPrefireCASFRI <- rbind(
    albertafires1_prefireMeltCASFRI,
    albertafires2_prefireMeltCASFRI,
    saskatchewanfires_prefireMeltCASFRI
  )

  ## re-do polygon IDs
  allPrefireCASFRI$P_ID <- 1:nrow(allPrefireCASFRI)

  ## WATER DATA ----
  # files = c("water-abta", "water-sask")
  # folder = "data/fires_Dave/Projected_renamed"
  #
  # for(x in files) {
  #   eval(parse(text = paste0(
  #     sub("-", "_", x), " <- st_read(file.path(folder", ", paste0('", x,"', '.shp')))"
  #   )))
  # }

  ## TOPO DATA ----
  ## data used in Ferster et al 2016, see ~/Colin_forestsMDPI/DEM/topo_names.R
  ## using .shp instead of dbf, so that an intersection can be made with pre and post fire data
  files = c("alta24.shp", "alta77_revise.shp", "sask29.shp")

  DEMList <- suppressWarnings(
    lapply(file.path(topoDataPath, files), st_read)
  )
  names(DEMList) <- sub(".shp", "", files)

  ## change column names (see ~/Colin_forestsMDPI/DEM/topo_names.R)
  colNames <- c(
    "gridID",
    "Aspect",
    "CTI",
    "Curv",
    "PctSlope",
    "SCOS",
    "DegSlope",
    "SlopePosition",
    "Elevation",
    "SSIN",
    "SurfAspectRatio",
    "SurfReliefRatio",
    "TRASP"
  )

  DEMList <- lapply(
    DEMList,
    FUN = function(shp, colNames) {
      ## one of the datasets contains fire names
      if (any(grepl("alta77", names(shp)))) {
        colNames <- c("fireName", colNames)
      }

      names(shp) <- c(colNames, "geometry")

      ## remove fireName column, should it exist
      if (any(names(shp) == "fireName")) {
        shp$fireName <- NULL
      }

      shp
    },
    colNames = colNames
  )

  ## bind
  DEM <- do.call(rbind, DEMList) ## need do.call to deal with
  DEM <- st_transform(DEM, st_crs(ABSK_fireEventsSev))

  ## WEATHER DATA ----------
  fireWeatherLs <- Cache(
    prepFireWeather,
    folder = weatherDataPath,
    userTags = "fireWeatherLs",
    useCache = doCache,
    cacheId = "b7e137c08bde718e"
  )

  ## ECOREGIONS TABLE -------
  fireEcoregions <- read.xlsx(
    "data/fires_Dave/all129-overview.xls",
    sheetName = "all"
  ) %>%
    data.table(.)

  ## remove unnecesary columns
  cols <- grep("Unma|zone|NR", names(fireEcoregions), value = TRUE)
  fireEcoregions <- fireEcoregions[, ..cols]

  setnames(fireEcoregions, "Unmae", "FIRE_NAME")

  ## remove repeated fires
  fireEcoregions[, FIRE_NAME := toupper(FIRE_NAME)]
  fireEcoregions[
    FIRE_NAME != "CONTEST #2",
    FIRE_NAME := gsub("[[:digit::]]", "", FIRE_NAME)
  ]

  fireEcoregions <- unique(fireEcoregions)

  ## Change Alfred to Alfred Lake
  fireEcoregions[FIRE_NAME == "ALFRED", FIRE_NAME := "ALFRED LAKE"]

  ## Remove empty fire names and convert to uppercase
  fireEcoregions <- fireEcoregions[!is.na(FIRE_NAME)]
  fireEcoregions[, FIRE_NAME := toupper(FIRE_NAME)]

  ## correct ecoregions:
  ## Livock fire says "Foothills" in NR2, but Boreal Forest in NR1, I will put foothills on NR1
  ## Little Smoky and Gregg River fires have Czone1 as B. Plais, but Montane Cordillera  for Czone2 and Foothills in either NR1 or NR2, I will put M. Cordillera in Czone1
  fireEcoregions[
    NR2 == "Foothills" & !grepl("Rocky|Foothills", NR1),
    NR1 := "Foothills"
  ]
  fireEcoregions[
    grepl("Boreal", Czone1) & grepl("Montane", Czone2),
    Czone1 := Czone2
  ]

  ## drop columns that are no longer necessary (and only confuse things!)
  fireEcoregions[, Czone2 := NULL]
  fireEcoregions[, NR2 := NULL]

  ## -------------------------------------------------
  ## JOIN DATA ---------------------------------------
  ## clean-up before joining
  rm(
    list = c(
      "ABinvs",
      "allVars",
      "files",
      "funs",
      "varInfo",
      "j",
      "tablesDir",
      "x",
      "colNames",
      "ABSK_fireEvents",
      "ABSK_fireEvents.dt",
      grep(
        "firesABSK|DEMList|ABSK_distPatchSev|postfire|prefire|alberta|saskatchewan",
        ls(),
        value = TRUE
      )
    )
  )
  amc::.gc()

  pathToSaveDir <- file.path(
    "analyses/fireDataJoins",
    paste0("res", resolution, "m")
  )
  cacheExtra <- CacheDigest(list(ABSK_fireEventsSev, allPrefireCASFRI, DEM, fireWeatherLs$fireWeather))

  ABSK_AllData <- Cache(
    joinSevVegTopoWeatherData,
    sevDataSf = ABSK_fireEventsSev,
    vegDataSf = allPrefireCASFRI,
    topoDataSf = DEM,
    weatherDataDt = copy(fireWeatherLs$fireWeather),
    resolution = resolution,
    saveDir = pathToSaveDir,
    doAll = bindAllFires,
    userTags = "ABSK_AllData",
    useCache = doCache,
    cacheId = "94b3ae7e62875fbf",  ## cache is saying the hash differs due to supplied tags
    omitArgs = c("userTags", "doAll", "saveDir", "sevDataSf", "vegDataSf", "topoDataSf", "weatherDataDt"),
    .cacheExtra = cacheExtra
  )

  ## clean-up
  rm(
    list = c(
      "fireWeatherLs",
      "allPrefireCASFRI",
      grep("DEM|ABSK_fireEvents", ls(), value = TRUE)
    )
  )
  amc::.gc()

  ## make sure some Veg. data classes are the correct type
  cols <- c(
    "CROWN_CLOSURE_LOWER",
    "CROWN_CLOSURE_UPPER",
    "DIST1_EXTENT_LOWER",
    "DIST1_EXTENT_UPPER",
    "DIST2_EXTENT_LOWER",
    "DIST2_EXTENT_UPPER",
    "LAYER",
    "LAYER_RANK",
    "STAND_STRUCTURE_PER",
    "HEIGHT_UPPER",
    "HEIGHT_LOWER",
    "SPEC[[:digit:]]*_PER",
    "ORIGIN"
  )
  cols <- grep(paste(cols, collapse = "|"), names(ABSK_AllData), value = TRUE)

  myAsNumeric <- function(x) as.numeric(as.character(x))
  ABSK_AllData[, (cols) := lapply(.SD, myAsNumeric), .SDcols = cols]

  ## join ecoregions
  setkey(fireEcoregions, FIRE_NAME)
  setkey(ABSK_AllData, FIRE_NAME)
  ABSK_AllData <- fireEcoregions[ABSK_AllData]

  ## Clean up and free memory
  rm(fireEcoregions)
  amc::.gc()

  return(ABSK_AllData)
}


#' Load, clean and bind the ABSK post-fire severity shapefiles
#'
#' Reads the Alberta and Saskatchewan post-fire severity shapefiles, renames and
#' cleans their fields, harmonizes column classes, recodes severity classes onto
#' a common percent-mortality scale (with a continuous `SEV_CONT`), fixes known
#' fire-year errors, and row-binds them. Called internally by
#' [ABSKfires_DataPrep()].
#'
#' @param files character vector of shapefile base names to read.
#' @param fireDataPath character. Folder path holding the shapefiles and their
#'   field-correspondence tables.
#'
#' @return an `sf` object of the bound, cleaned post-fire data.
#' @author Ceres Barros
#' @keywords internal
cleanAndBindFireData <- function(files, fireDataPath) {
  for (x in files) {
    suppressWarnings(
      eval(parse(
        text = paste0(
          x,
          " <- st_read(file.path(fireDataPath",
          ", paste0('",
          x,
          "', '.shp')))"
        )
      ))
    )
  }

  ## water polygons in AB2 (have FIRE_CODE == 9)
  albertafires2_postfire <- albertafires2_postfire[
    albertafires2_postfire$FIRE_CODE != "9",
  ]

  ## CHANGE NAMES AND REMOVE UNWANTED VARIABLES
  albertafires1_postfire <- renameCleanSfFields(
    sfObj = albertafires1_postfire,
    namesTable = read.table(
      file.path(fireDataPath, "alberta1Postfire_varCorresp.txt"),
      header = TRUE
    )
  )
  albertafires2_postfire <- renameCleanSfFields(
    sfObj = albertafires2_postfire,
    namesTable = read.table(
      file.path(fireDataPath, "alberta2Postfire_varCorresp.txt"),
      header = TRUE
    )
  )
  saskatchewanfires_postfire <- renameCleanSfFields(
    sfObj = saskatchewanfires_postfire,
    namesTable = read.table(
      file.path(fireDataPath, "saskatchewanPostfire_varCorresp.txt"),
      header = TRUE
    )
  )

  ## reorder columns
  if (
    all(
      setequal(names(albertafires1_postfire), names(albertafires2_postfire)),
      setequal(names(albertafires1_postfire), names(saskatchewanfires_postfire))
    )
  ) {
    albertafires2_postfire <- albertafires2_postfire[, names(
      albertafires1_postfire
    )]
    saskatchewanfires_postfire <- saskatchewanfires_postfire[, names(
      albertafires1_postfire
    )]
  } else {
    stop("column names differ")
  }

  ## uniformize column classes between sf objs
  varInfo <- data.frame(
    name = names(st_set_geometry(albertafires1_postfire, NULL)),
    class = sapply(st_set_geometry(albertafires1_postfire, NULL), class),
    stringsAsFactors = FALSE
  )
  funs <- paste0("as.", varInfo$class)

  ## didn't manage to do all vars at the same time..
  for (j in 1:nrow(varInfo)) {
    albertafires2_postfire[, varInfo$name[j]] <- sapply(
      albertafires2_postfire[, varInfo$name[j], drop = TRUE],
      funs[[j]]
    )
    saskatchewanfires_postfire[, varInfo$name[j]] <- sapply(
      saskatchewanfires_postfire[, varInfo$name[j], drop = TRUE],
      funs[[j]]
    )
  }

  ## convert alberta1 classes (% survival) to match alberta2 and saskatchewan (mortality classes)
  ## and create a continuous severity variable in % mortality
  albertafires1_postfire$SEV_CLASS <- as.character(
    albertafires1_postfire$SEV_CLASS
  )
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "100%"
  ] <- "0"
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "75-99%"
  ] <- "1"
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "50-74%"
  ] <- "2"
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "25-49%"
  ] <- "3"
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "6-24%"
  ] <- "4"
  albertafires1_postfire$SEV_CLASS[
    albertafires1_postfire$SEV_CLASS == "0-5%"
  ] <- "5"
  albertafires1_postfire$SEV_CLASS <- as.numeric(
    albertafires1_postfire$SEV_CLASS
  )
  albertafires1_postfire$SEV_CONT[albertafires1_postfire$SEV_CLASS == 0] <- 0
  albertafires1_postfire$SEV_CONT[
    albertafires1_postfire$SEV_CLASS == 1
  ] <- median(c(1, 25))
  albertafires1_postfire$SEV_CONT[
    albertafires1_postfire$SEV_CLASS == 2
  ] <- median(c(26, 50))
  albertafires1_postfire$SEV_CONT[
    albertafires1_postfire$SEV_CLASS == 3
  ] <- median(c(51, 75))
  albertafires1_postfire$SEV_CONT[
    albertafires1_postfire$SEV_CLASS == 4
  ] <- median(c(76, 94))
  albertafires1_postfire$SEV_CONT[
    albertafires1_postfire$SEV_CLASS == 5
  ] <- median(c(95, 100))

  albertafires2_postfire$SEV_CLASS <- as.numeric(as.character(
    albertafires2_postfire$SEV_CLASS
  ))
  albertafires2_postfire$SEV_CONT[albertafires2_postfire$SEV_CLASS == 0] <- 0
  albertafires2_postfire$SEV_CONT[
    albertafires2_postfire$SEV_CLASS == 1
  ] <- median(c(1, 25))
  albertafires2_postfire$SEV_CONT[
    albertafires2_postfire$SEV_CLASS == 2
  ] <- median(c(26, 50))
  albertafires2_postfire$SEV_CONT[
    albertafires2_postfire$SEV_CLASS == 3
  ] <- median(c(51, 75))
  albertafires2_postfire$SEV_CONT[
    albertafires2_postfire$SEV_CLASS == 4
  ] <- median(c(76, 94))
  albertafires2_postfire$SEV_CONT[
    albertafires2_postfire$SEV_CLASS == 5
  ] <- median(c(95, 100))

  saskatchewanfires_postfire$SEV_CLASS <- as.numeric(as.character(
    saskatchewanfires_postfire$SEV_CLASS
  ))
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 0
  ] <- 0
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 1
  ] <- median(c(1, 25))
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 2
  ] <- median(c(26, 50))
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 3
  ] <- median(c(51, 75))
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 4
  ] <- median(c(76, 94))
  saskatchewanfires_postfire$SEV_CONT[
    saskatchewanfires_postfire$SEV_CLASS == 5
  ] <- median(c(95, 100))

  albertafires1_postfire$Province <- "AB"
  albertafires2_postfire$Province <- "AB"
  saskatchewanfires_postfire$Province <- "SK"

  ## correction of fire years and convert to numeric
  ## see data/fires_Dave/all129-overview.xls

  albertafires2_postfire$FIRE_YEAR <- as.character(
    albertafires2_postfire$FIRE_YEAR
  )
  saskatchewanfires_postfire$FIRE_YEAR <- as.character(
    saskatchewanfires_postfire$FIRE_YEAR
  )

  ## LETTER Y fire
  albertafires2_postfire$FIRE_YEAR <- sub(
    "<1953",
    "1953",
    albertafires2_postfire$FIRE_YEAR
  )

  ## MEIKLE fire
  albertafires2_postfire$FIRE_YEAR <- sub(
    "195X",
    "1952",
    albertafires2_postfire$FIRE_YEAR
  )

  ## HALVERSON fire
  albertafires2_postfire$FIRE_YEAR <- sub(
    "194X",
    "1945",
    albertafires2_postfire$FIRE_YEAR
  )

  ## Alfred fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Alfred"
  ] <- "1981"

  ## Brett fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Brett"
  ] <- "1977"

  ## Carlton fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Carlton"
  ] <- "1980"

  ## Dillon Lake fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Dillon Lake"
  ] <- "1977"

  ## Elk fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Elk"
  ] <- "1983"

  ## Harry Lake fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Harry Lake"
  ] <- "1980"

  ## McArther fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "McArther"
  ] <- "1984"

  ## Rail fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Rail"
  ] <- "1984"

  ## Rainbow fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Rainbow"
  ] <- "1986"

  ## Sixty fire
  saskatchewanfires_postfire$FIRE_YEAR[
    saskatchewanfires_postfire$FIRE_NAME == "Sixty"
  ] <- "1981"

  albertafires1_postfire$FIRE_YEAR <- as.numeric(as.character(
    albertafires1_postfire$FIRE_YEAR
  ))
  albertafires2_postfire$FIRE_YEAR <- as.numeric(as.character(
    albertafires2_postfire$FIRE_YEAR
  ))
  saskatchewanfires_postfire$FIRE_YEAR <- as.numeric(as.character(
    saskatchewanfires_postfire$FIRE_YEAR
  ))

  ## bind and return
  firesABSK <- rbind(
    albertafires1_postfire,
    albertafires2_postfire,
    saskatchewanfires_postfire
  )

  return(firesABSK)
}


#' Data preparation wrapper function -- for caching data prep steps
#'
#' Builds the per-pixel analysis table for the Alberta and Saskatchewan
#' fires by merging fire severity, pre-fire vegetation (inventory/CASFRI),
#' topography and fire-weather data, then cleaning and recoding it so that
#' forested and non-forested pixels can be modelled together. The merge
#' ([ABSKfires_DataPrep()]) and weather summaries ([summarizeABSK_AllData()])
#' are cached with `reproducible::Cache()`.
#'
#' @details
#' **Rows and columns removed.** Event-perimeter patches
#' (`PatchType == "eventPerim"`) are excluded. These are the outer fire-event
#' polygons created when [ABSKfires_DataPrep()] calls [defineFireEvents()]
#' (see also [.calculateFireEvents()] and Andison 2012), so only disturbed
#' patches and island/matrix remnants are kept. Columns that are entirely
#' `NA` or entirely 0 are also removed, and the land-cover source columns
#' are merged into `LandCover` (see below).
#'
#' **Weather.** Daily fire-weather variables are summarised over the first
#' three days of burning.
#'
#' **Vegetation.** Species cover is aggregated into flammable conifers
#' (`FlamConif`: white, black and Engelmann spruce; lodgepole and jack pine),
#' firs (`Abie`) and deciduous species (`Decid`: trembling aspen, balsam
#' poplar, paper birch); `Lari lari` is renamed `Lari`. `STAND_AGE` is the
#' fire year minus `ORIGIN_UPPER`, so it can be negative.
#'
#' **Land cover, forest status and wetlands.** The three CASFRI non-forest
#' columns, `NATURALLY_NON_VEG` (naturally non-vegetated),
#' `NON_FORESTED_VEG` (non-forested vegetation) and `NON_FORESTED_ANTHRO`
#' (anthropogenic non-forest), are merged into a single `LandCover` column
#' and then dropped. Each pixel takes the code from whichever column is set,
#' and the function warns if more than one is set. Codes follow the CASFRI
#' standard: see [ABToCASFRI()] and [SKToCASFRI()] for how the AB and SK
#' inventories were converted, and the CASFRI manual for code definitions.
#' Pixels without a non-forest code get `LandCover = "PF"` (productive
#' forest). `isForest` is `TRUE` for these pixels, except wetlands whose
#' vegetation modifier is not forested or treed (including missing), which
#' are non-forest. Wetlands are identified in `LandCover` by a
#' `"_wet_<WETLAND_CLASS>"` suffix (e.g. `"PF_wet_B"`), or as
#' `"wet_<WETLAND_CLASS>"` when a non-forested wetland has no other code.
#' The `WETLAND_*` columns are kept: `"notWetland"` for non-wetland pixels,
#' and `"unknown"` for missing modifiers of wetland pixels. The original
#' `PRODUCTIVE_FOREST` flag is checked against `isForest`/`LandCover` and
#' then dropped (see **Consistency checks**).
#'
#' **Soil moisture.** `SMR` is also given as an ordinal (`SMR_ord`, dry = 1
#' to aquatic = 5) and a binary (`SMR_wet`, wet or aquatic). Missing `SMR`
#' is inferred only from land-cover codes that imply it (water/ice/rock-type
#' codes `WA`, `RI`, `OC`, `LA`, `SI`, `TF`, `LG` as aquatic; flooded `FL`
#' as wet); all other missing values become `"unknown"`.
#'
#' **Missing values.** So that non-forest pixels are not dropped from
#' models, missing stand and species attributes (age, height, origin, crown
#' closure, species cover, understorey) are set to 0, `LAYER`/`LAYER_RANK`
#' to 1, `SITE_CLASS` to `"unknown"`, and disturbances to `"notDisturbed"`
#' with year/extent 0. Missing `STAND_STRUCTURE` is set to multi-layered
#' (`"M"`) for forest polygons with more than one layer and single-layered
#' (`"S"`) otherwise.
#'
#' **Response.** Severity is rescaled to a proportion (`SEV_PROP`, 0--1),
#' with the top class (97.5%) set to 1.
#'
#' **Consistency checks.** The function stops if a wetland modifier is set
#' without a wetland class, or if the original `PRODUCTIVE_FOREST` flag
#' disagrees with the derived `isForest`/`LandCover`. These guard against
#' changes in the input inventories (AB, SK and CASFRI conventions).
#'
#' @param resolution numeric. in meters. Defaults to 30m.
#' @param doCache logical. Activates/deactivates caching. Passed to Cache
#' @param fireDataPath character. Folder path to fire severity data.
#' @param vegDataPath character. Folder path to pre-fire vegetation data.
#' @param topoDataPath character. Folder path to topography data.
#' @param weatherDataPath character. Folder path to fire weather data.
#'
#' @returns a `data.table` with one row per pixel, containing the cleaned
#'   predictors, `isForest`, `LandCover` and the response `SEV_PROP`.
#'   Character columns are factors, and `SMR_ord` is ordered.
#'
dataPrepWrapper <- function(resolution = 30,
                            fireDataPath = "data/fires_Dave/fireSev",
                            vegDataPath = "data/fires_Dave/prefireVeg",
                            topoDataPath = "data/fires_Dave/DEM/Grid30Intersect",
                            weatherDataPath = "data/fires_Dave/fireWeather",
                            doCache = TRUE) {

  message(cyan("Joining severity, vegetation, topo. and weather datasets..."))
  ABSK_AllData <- Cache(ABSKfires_DataPrep,
                        fireDataPath = fireDataPath,
                        vegDataPath = vegDataPath,
                        topoDataPath = topoDataPath,
                        weatherDataPath = weatherDataPath,
                        resolution = resolution,
                        cacheId = "2a6849eca671d72b",
                        doCache = doCache,
                        bindAllFires = FALSE,
                        useCache = doCache,
                        userTags = "ABSKfires_DataPrep",
                        omitArgs = c("bindAllFires", "doCache", "userTags"))

  ## exclude event perimeter patch type
  # memory.limit(size = 64000)
  ABSK_AllData <- subset(x = ABSK_AllData, PatchType != "eventPerim")
  amc::.gc()

  ## remove columns with no data
  keepCols <- sapply(ABSK_AllData, FUN = function(x) !all(is.na(x)))
  ABSK_AllData <- ABSK_AllData[, .SD, .SDcols = keepCols]
  keepCols2 <- sapply(ABSK_AllData, FUN = function(x) !all(x == 0, na.rm = TRUE))
  ABSK_AllData <- ABSK_AllData[, .SD, .SDcols = keepCols2]
  amc::.gc()

  ## calculate stand age at fire year by subtracting fire year - makes negative values
  ABSK_AllData[!is.na(ORIGIN_UPPER), STAND_AGE := FIRE_YEAR - ORIGIN_UPPER]

  ## convert SMR to ordinal variable (moister as values increase)
  ABSK_AllData[SMR == "D", SMR_ord := 1]
  ABSK_AllData[SMR == "F", SMR_ord := 2]
  ABSK_AllData[SMR == "M", SMR_ord := 3]
  ABSK_AllData[SMR == "W", SMR_ord := 4]
  ABSK_AllData[SMR == "A", SMR_ord := 5]

  ABSK_AllData[, SMR_ord := as.ordered(SMR_ord)]

  ## summarise weather data - faster if not cached
  message(cyan("Summarising weather data..."))

  # cacheExtra <- CacheDigest(ABSK_AllData) ## too slow
  seed <- .Random.seed
  set.seed(1234)
  cacheExtra <- CacheDigest(ABSK_AllData[sample(1:nrow(ABSK_AllData), size = 5000, replace = FALSE),])
  set.seed(seed)
  summaryABSK_AllData <- Cache(summarizeABSK_AllData,
                               DT = ABSK_AllData,
                               dim = cacheExtra,
                               days = 1:3,
                               omitArgs = c("DT"),
                               cacheId = "920174dd1dd11cc4",
                               showSimilar = TRUE,
                               useCache = doCache)

  ## collapse species into more generic categories
  message(cyan("Aggregating species..."))
  summaryABSK_AllData[, FlamConif := sum(`Pice glau`, `Pice mari`, `Pice enge`,
                                         `Pinu cont`, `Pinu bank`, na.rm = TRUE),
                      by = pixID]
  summaryABSK_AllData[, Abie := sum(`Abie bals`, `Abie lasi`, na.rm = TRUE),
                      by = pixID]
  summaryABSK_AllData[, Decid := sum(`Popu trem`, `Popu balb`, `Betu papy`, na.rm = TRUE),
                      by = pixID]

  ## change Lari lari to simpler name
  setnames(summaryABSK_AllData, "Lari lari", "Lari")

  ## collapse non-forested variables
  message(cyan("Aggregating non-forested classes..."))
  if (dim(summaryABSK_AllData[!is.na(NATURALLY_NON_VEG) & !is.na(NON_FORESTED_VEG)])[1] |
      dim(summaryABSK_AllData[!is.na(NATURALLY_NON_VEG) & !is.na(NON_FORESTED_ANTHRO)])[1] |
      dim(summaryABSK_AllData[!is.na(NON_FORESTED_VEG) & !is.na(NON_FORESTED_ANTHRO)])[1])
    warning("> 1 non-forest class type present")

  collapseCols <- function(x) {
    x <- unlist(x)
    names(x) <- NULL
    if (all(is.na(x)))
      NA_character_
    else
      x[!is.na(x)]
  }

  ## collapse non forest veg types into a single column
  cols <- c("NATURALLY_NON_VEG", "NON_FORESTED_VEG", "NON_FORESTED_ANTHRO")
  summaryABSK_AllData[, (cols) := lapply(.SD, as.character), .SDcols = cols]
  summaryABSK_AllData[, LandCover := collapseCols(c(.SD)), .SDcols = cols, by = pixID]
  summaryABSK_AllData[, (cols) := NULL]

  summaryABSK_AllData[, isForest := 0]
  summaryABSK_AllData[is.na(LandCover), isForest := 1]
  ## the line above isn't always true as some wetlands (w/ LandCover == NA) are not forests
  summaryABSK_AllData[!is.na(WETLAND_CLASS) & !WETLAND_VEG_MOD %in% c("F", "T"), isForest := 0]

  ## If LandCover is NA and is either not a wetland or a treed wetland, then it's a 'productive forest'
  summaryABSK_AllData[is.na(LandCover) & isForest == 1, LandCover := "PF"]  ## for "productive forest"


  ## Replace NA's with sensible values to avoid excluding non-forested points from analyses
  ## NAs -> 0:
  forAtts <- c("UNDERSTOREY", "STAND_AGE",
               "HEIGHT_UPPER", "HEIGHT_LOWER",
               "ORIGIN_UPPER", "ORIGIN_LOWER",
               "CROWN_CLOSURE_LOWER", "CROWN_CLOSURE_UPPER", "STAND_STRUCTURE_PER",
               "Decid", "Abie", "FlamConif",
               "Pice glau", "Pinu cont", "Pice mari", "Lari", "Popu trem",
               "Betu papy", "Abie bals", "Pinu bank", "Pice enge", "Abie lasi", "Popu balb")

  for (col in forAtts) {
    if (is.null(summaryABSK_AllData[[col]])) next
    rowIDs <- which(is.na(summaryABSK_AllData[[col]]))
    set(summaryABSK_AllData, rowIDs, col, 0L)
  }

  ## NAs -> 1:
  forAtts <- c("LAYER", "LAYER_RANK")
  for (col in forAtts) {
    if (is.null(summaryABSK_AllData[[col]])) next
    rowIDs <- which(is.na(summaryABSK_AllData[[col]]))
    set(summaryABSK_AllData, rowIDs, col, 1L)
  }

  ## Site productivity -- NA's replaced with "unknown"
  summaryABSK_AllData[is.na(SITE_CLASS), SITE_CLASS := "unknown"]

  ## Disturbances -- DIST2/3 may not exist.
  summaryABSK_AllData[is.na(DIST1), DIST1 := "notDisturbed"]

  forAtts <- c("DIST1_YEAR", "DIST1_EXTENT_UPPER", "DIST1_EXTENT_LOWER")
  for (col in forAtts) {
    if (is.null(summaryABSK_AllData[[col]])) next
    rowIDs <- which(is.na(summaryABSK_AllData[[col]]))
    set(summaryABSK_AllData, rowIDs, col, 0L)
  }

  if (!is.null(summaryABSK_AllData[["DIST2"]])) {
    summaryABSK_AllData[is.na(DIST2), DIST2 := "notDisturbed"]
    forAtts <- c("DIST2_YEAR", "DIST2_EXTENT_UPPER", "DIST2_EXTENT_LOWER")
    for (col in forAtts) {
      if (is.null(summaryABSK_AllData[[col]])) next
      rowIDs <- which(is.na(summaryABSK_AllData[[col]]))
      set(summaryABSK_AllData, rowIDs, col, 0L)
    }
  }

  if (!is.null(summaryABSK_AllData[["DIST3"]])) {
    summaryABSK_AllData[is.na(DIST3), DIST3 := "notDisturbed"]
    forAtts <- c("DIST3_YEAR", "DIST3_EXTENT_UPPER", "DIST3_EXTENT_LOWER")
    for (col in forAtts) {
      if (is.null(summaryABSK_AllData[[col]])) next
      rowIDs <- which(is.na(summaryABSK_AllData[[col]]))
      set(summaryABSK_AllData, rowIDs, col, 0L)
    }
  }

  ## Soil moisture regime -- round 1
  summaryABSK_AllData[, SMR_ord := as.integer(SMR_ord)]  ## remove levels first

  ## for the next ones deal with forest and non-forest veg differently.
  nonForestDT <- summaryABSK_AllData[isForest == 0]
  forestDT <- summaryABSK_AllData[isForest == 1]

  ## Wetlands - if not-NA, wetlands get LandCover with a "wet" suffix and the wetland code
  forestDT[!is.na(WETLAND_CLASS), LandCover := paste(LandCover, "wet", WETLAND_CLASS, sep = "_")]
  nonForestDT[!is.na(WETLAND_CLASS) & !is.na(LandCover), LandCover := paste(LandCover, "wet", WETLAND_CLASS, sep = "_")]
  nonForestDT[!is.na(WETLAND_CLASS) & is.na(LandCover), LandCover := paste("wet", WETLAND_CLASS, sep = "_")]

  ## Soil moisture regime - round 2
  ## no need to do this for forestDT as LandCover won't match the codes
  LCcodes <- c("WA", "RI", "OC", "LA", "SI", "TF", "LG")
  nonForestDT[is.na(SMR) & sub("_wet_.*", "", LandCover) %in% LCcodes,
              `:=`(SMR = "A", SMR_ord = 5L)]

  LCcodes <- c("FL")
  nonForestDT[is.na(SMR) & sub("_wet_.*", "", LandCover) %in% LCcodes,
              `:=`(SMR = "W", SMR_ord = 4L)]

  ## remaining NAs become unknown
  nonForestDT[is.na(SMR), SMR := "unknown"]
  forestDT[is.na(SMR), SMR := "unknown"]


  ## STAND_STRUCTURE - assuming a single layer (S) if not specified
  forestDT[is.na(STAND_STRUCTURE) & any(LAYER > 1, na.rm = TRUE), STAND_STRUCTURE := "M", by = P_ID]
  forestDT[is.na(STAND_STRUCTURE) & !any(LAYER > 1, na.rm = TRUE), STAND_STRUCTURE := "S", by = P_ID]
  nonForestDT[is.na(STAND_STRUCTURE), STAND_STRUCTURE := "S"]

  summaryABSK_AllData <- rbind(forestDT, nonForestDT)

  ## check Wetland NA matches now that the full dataset is back
  ## is.na(wetland columns) get "notWetland" if NA's match, or unknown if main wetland class is not NA.
  ## note that WETLAND_CLASS needs to come last for the checks to work.
  forAtts <- c("WETLAND_VEG_MOD", "WETLAND_LAND_MOD", "WETLAND_LOCAL_MOD", "WETLAND_CLASS")
  for (col in forAtts) {
    if (is.null(summaryABSK_AllData[[col]])) next
    if (any(is.na(summaryABSK_AllData[["WETLAND_CLASS"]]) & !is.na(summaryABSK_AllData[[col]]))) {
      stop("WETLAND_CLASS is NA, but associated modifiers are not.")
    }
    if (col != "WETLAND_CLASS") {
      summaryABSK_AllData[!is.na(summaryABSK_AllData[["WETLAND_CLASS"]]) & is.na(summaryABSK_AllData[[col]]), (col) := "unknown"]
      summaryABSK_AllData[is.na(summaryABSK_AllData[["WETLAND_CLASS"]]) & is.na(summaryABSK_AllData[[col]]), (col) := "notWetland"]
    } else {
      summaryABSK_AllData[is.na(summaryABSK_AllData[[col]]), (col) := "notWetland"]
    }
  }

  ## create a binary wetland class
  summaryABSK_AllData[, isWetland := 1]
  summaryABSK_AllData[WETLAND_CLASS == "notWetland", isWetland := 0]

  ## remove PRODUCTIVE_FOREST column, as it should be coded as forest or not forest in other columns
  if (summaryABSK_AllData[PRODUCTIVE_FOREST != "PF", all(!isForest)]) {
    if (summaryABSK_AllData[PRODUCTIVE_FOREST == "PF", all(isForest)]) {
      ## PRODUCTIVE_FOREST column can be removed, as it is coded into a non-forest type in `LandCover`
      summaryABSK_AllData[, PRODUCTIVE_FOREST := NULL]
    } else {
      if (summaryABSK_AllData[PRODUCTIVE_FOREST == "PF" & !isForest, all(!is.na(LandCover))]) {
        ## PRODUCTIVE_FOREST column can be removed, as it is coded into a non-forest type in `LandCover`
        summaryABSK_AllData[, PRODUCTIVE_FOREST := NULL]
      } else {
        stop("There is a mismatch between land-cover/forest type columns")
      }
    }
  } else {
    stop("There is a mismatch between land-cover/forest type columns")
  }


  ## create another LC variable that groups some LC types and reduces data sparsity
  summaryABSK_AllData[grepl("^BR|^HG|^SL|^ST", LandCover), LandCoverReduced := "veg"]
  summaryABSK_AllData[grepl("^PF", LandCover), LandCoverReduced := "PF"]
  summaryABSK_AllData[grepl("^LA|^RI|^FA|^IN", LandCover), LandCoverReduced := "nonVeg"]
  summaryABSK_AllData[grepl("wet", LandCover), LandCoverReduced := paste0(LandCoverReduced, "_wet")]

  summaryABSK_AllData[grepl("NA_wet", LandCoverReduced), LandCoverReduced := "veg_wet"]   ## wetlands are vegetated even if they had an absent LC class

  summaryABSK_AllData[, LandCoverReduced := as.factor(LandCoverReduced)]

  ## rescale severity from 0-1
  message(cyan("Rescaling severity to [0,1], and converting 97.5% severity to 100%..."))

  summaryABSK_AllData[, SEV_PROP := SEV_CONT/100]
  ## convert the highest fire severity to 1
  summaryABSK_AllData[SEV_PROP == 0.9750, SEV_PROP := 1.0]

  ## change some columns to numeric
  cols <- grep("mean|max|min|cv|range|pixID|P_ID|Duration|ORIGIN|HEIGHT|isForest|SEV_PROP|Aspect|^CTI$|PctSlope|SurfReliefRatio|SurfAspectRatio|Elevation", names(summaryABSK_AllData), value = TRUE)
  str(summaryABSK_AllData[, ..cols])
  summaryABSK_AllData <- summaryABSK_AllData[, (cols) := lapply(.SD, as.numeric), .SDcols = cols]

  ## calculate SMR_wet
  message(cyan("Creating binary 'wet' SMR variable..."))
  summaryABSK_AllData[, SMR_wet := as.integer(grepl("4|5", SMR_ord))]
  summaryABSK_AllData[is.na(SMR_ord), SMR_wet := NA]

  ## fix Area column (not used but still)
  message(cyan("Data fixes and column class adjustments..."))
  summaryABSK_AllData[, Area := as.integer(sub(",", "", Area))]

  ## disturbance years and percentages should be integer
  cols <- grep("YEAR|_PER$", names(summaryABSK_AllData), value = TRUE)
  summaryABSK_AllData[, (cols) := lapply(.SD, as.integer), .SDcols = cols]

  ## make some columns factors
  cols <- unique(c("FIRE_NAME", "Czone1", "NR1", names(which(sapply(summaryABSK_AllData, is.character)))))
  summaryABSK_AllData <- summaryABSK_AllData[, (cols) := lapply(.SD, as.factor), .SDcols = cols]

  ## make SMR_ord ordered again
  summaryABSK_AllData[, SMR_ord := as.ordered(SMR_ord)]

  ## make some columns boolean
  cols <- c("UNDERSTOREY", "isForest", "SMR_wet", "isWetland")
  summaryABSK_AllData <- summaryABSK_AllData[, (cols) := lapply(.SD, as.logical), .SDcols = cols]

  ## exclude non-vegetated pixels that have severity > 0-- these are likely errors
  summaryABSK_AllData <- summaryABSK_AllData[!(grepl("^LA|^RI|^FA|^IN", LandCover) & SEV_PROP > 0),]

  return(summaryABSK_AllData)
}
