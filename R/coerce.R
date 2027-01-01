# Schema-aware coercion of SeaTable results after nat.python::pandas2df().
#
# pandas2df() flattens object columns whose cells are all scalar, but leaves
# array-valued cells -- i.e. SeaTable multiple-select columns -- as R
# list-columns, and does not apply SeaTable's per-column types. That schema-aware
# step lived in fafbseg and was dropped when flytable_query became
# seatable_query. These are ports of fafbseg's flytable2df / flytable_fix_coltypes
# / flytable_parse_date, carried over as-is because the behaviour (multi-select
# NaN shapes, date formats, batch artefacts) is subtle and proven against live
# tables. Adaptations from the originals are limited and flagged inline:
#   * the `is.character(tidf)` self-lookup branch is dropped -- callers always
#     pass a resolved schema frame from seatable_columns();
#   * fafbseg's warn_hourly() nag is replaced by a silent base-R fallback.
# seatable_columns() carries the per-column `data` metadata (formats, options),
# so st_fix_coltypes() parses dates with each column's declared format; the
# NULL-tidf$data guard below only matters for callers passing a schema without
# it, where st_parse_date() falls back to format guessing.

#' @noRd
st_coerce_df <- function(df, tidf = NULL, collapse = TRUE) {
  if(!isTRUE(ncol(df)>0))
    return(df)
  # write round numbers out in full when they become text, i.e. not "1e+05"
  op=options(scipen=max(15, getOption("scipen")))
  on.exit(options(op))
  nr=nrow(df)
  listcols=sapply(df, is.list)
  for(i in which(listcols)) {
    # an unset cell in a list column (multiple-select, collaborator, image,
    # link, geolocation ...) can arrive as character(0)/NULL or as a scalar
    # NA/NaN, which is how pandas fills in rows that lack the key. Treat them
    # all as empty, rather than reading NaN as a literal value named "NaN"
    isna=vapply(df[[i]], function(v) length(v)==1 && is.na(v), logical(1))
    li=lengths(df[[i]])
    li[isna]=0L
    if(isTRUE(all(li==1))) {
      ul=unlist(df[[i]])
      if(!isTRUE(length(ul)==nr))
        warning("List column :", colnames(df)[i], " cannot be vectorised!")
      else df[[i]]=ul
    } else if(isTRUE(all(li %in% 0:1))) {
      # nzchar() on the list column itself doesn't do what's intended here
      # (it's always TRUE, since it stringifies each list element rather
      # than looking inside it) -- convert length-0/empty-string cells to
      # NA explicitly instead, one cell at a time (using the li computed
      # above, which already folds in the NA/NaN handling)
      df[[i]]=vapply(seq_along(df[[i]]), function(j) {
        v=df[[i]][[j]]
        if(li[j]==0 || !nzchar(v)) NA_character_ else as.character(v)
      }, character(1))
    } else if(!isFALSE(collapse)){
      if(isTRUE(collapse)) collapse=','
      collapsed=sapply(df[[i]], paste0, collapse=collapse)
      # paste0(character(0), collapse=...) gives "" not NA, which would
      # make an empty cell read back differently (NA vs "") purely because
      # some other row in the same batch happens to have multiple values --
      # keep empty cells as NA regardless, consistent with the two branches
      # above
      collapsed[li==0]=NA
      df[[i]]=collapsed
    } else
        warning("List column :", colnames(df)[i], " cannot be vectorised!")
  }
  if(is.null(tidf)) df else st_fix_coltypes(df, tidf=tidf)
}

#' @noRd
st_fix_coltypes <- function(df, tidf, tz='UTC') {
  coltypes=sapply(df, mode)
  for(col in colnames(df)) {
    sttype=tidf$type[match(col, tidf$name)]
    newtype=tidf$rtype[match(col, tidf$name)]
    curtype=coltypes[col]
    if(isTRUE(curtype==newtype) || coltypes[col]=="list") next
    if(col %in% c("_mtime", "_ctime") || isTRUE(sttype %in% c('mtime', 'ctime'))) {
      # one of the automatic timestamp columns, including user-named ones
      df[[col]]=st_parse_date(df[[col]], format = 'timestamp', tz=tz)
    } else {
      if(is.na(newtype)) next
      if(newtype=='POSIXct') {
        # use the column's declared date format from seatable_columns()'s
        # `data` metadata; st_parse_date() guesses when it is absent
        coldata=if(!is.null(tidf$data)) tidf$data[[match(col, tidf$name)]] else NULL
        df[[col]]=st_parse_date(df[[col]], colinfo = coldata, tz=tz)
      } else {
        newcol=try(methods::as(df[[col]], newtype), silent = T)
        if(inherits(newcol, 'try-error'))
          warning("Unable to change column: ", col, " to type: ", newtype)
        else {
          # pandas uses NaN for a blank in a numeric column: not the text "NaN"
          newcol[is.na(df[[col]])]=NA
          df[[col]]=newcol
        }
      }
    }
  }
  df
}

#' @noRd
st_parse_date <- function(x, colinfo=NULL,
                          format=c("guess", 'ymd', 'ymdhm', 'timestamp'),
                          tz='UTC', lubridate=NA) {
  formats=c(ymdhm="%Y-%m-%d %H:%M",
            ymdhms="%Y-%m-%d %H:%M:%S",
            ymd="%Y-%m-%d",
            timestamp="%Y-%m-%dT%H:%M:%OS%z")
  format=match.arg(format)
  # already parsed upstream, e.g. from a pandas datetime column
  if (inherits(x, 'POSIXt')) return(x)
  # system timestamps (_mtime, now()) are true instants: honour their offset
  instant <- identical(format, 'timestamp')
  format <- if(format!="guess") format
  else  if(!is.null(colinfo$format)) {
    if(colinfo$format=="YYYY-MM-DD HH:mm")
      "ymdhm"
    else if(colinfo$format=="YYYY-MM-DD")
      "ymd"
    else if (all(is.na(x) | !nzchar(x) |
                 grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}", x, perl = TRUE))) {
      # other formats, e.g. "DD/MM/YYYY HH:mm", only change how the web page
      # shows the date: the values themselves are still year-month-day
      if (grepl("H", colinfo$format, fixed = TRUE)) "ymdhm" else "ymd"
    } else {
      warning("Unrecognised date format:", colinfo$format)
      NA
    }
  } else {
    # inspect
    if(any(grepl("[0-9]{4}-[0-9]{2}-[0-9]{2}", x, perl=T))) {
      if(any(grepl("Z", x, fixed = T))) "ymdhms"
      else if(any(grepl("T", x, fixed = T))) "timestamp"
      else if(any(grepl("[0-2][0-9]:[0-5][0-9]", x, perl = T))) "ymdhm"
      else "ymd"
    } else {
      if(all(is.na(x)|!nzchar(x))) {
        warning("cannot parse empty date column")
      }
      else {
        warning("Unrecognised date format")
      }
      NA
    }
  }
  if(is.na(format)) return(x)
  # Since SeaTable 4 user date cells come back as ISO 8601 strings tagged
  # with the base's local offset (e.g. +01:00 in BST, Z in GMT). Writers
  # (see df2seatable) send zone-less UTC wall-clock times, which the server
  # stores as local, so that offset is spurious: keep the wall-clock digits and
  # read them as UTC, as older servers returned them. Date-only columns likewise
  # keep the calendar date as written.
  # Older servers, and the python client when there is no API gateway, instead
  # give "2021-08-05 08:30:00"; list_rows gives "2021-08-05 08:30". One column
  # can mix these, so bring them all to the same form.
  timed <- grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}", x,
                 perl = TRUE)
  if (any(timed) && !instant) {
    x[timed] <- sub("(\\.[0-9]+)?(Z|[+-][0-9]{2}:?[0-9]{2})?$", "", x[timed],
                    perl = TRUE)
    x[timed] <- sub("T", " ", x[timed], fixed = TRUE)
    if (identical(format, 'ymd')) x[timed] <- substr(x[timed], 1, 10)
    else {
      x <- sub("( [0-9]{2}:[0-9]{2})$", "\\1:00", x, perl = TRUE)
      format <- "ymdhms"
    }
  }
  if (identical(format, 'timestamp')) {
    # add seconds if missing, then normalise the zone to +hhmm, which both
    # lubridate and base::strptime understand; no zone at all is read as UTC
    x <- sub("(T[0-9]{2}:[0-9]{2})(Z|[+-]|$)", "\\1:00\\2", x, perl = TRUE)
    x <- sub("Z$", "+0000", x)
    x <- sub("([+-][0-2][0-9]):([0-5][0-9])$", "\\1\\2", x, perl = TRUE)
    nozone <- !is.na(x) & grepl("T[0-9:.]+$", x, perl = TRUE)
    x[nozone] <- paste0(x[nozone], "+0000")
  }
  # a column can also hold cells with no time of day: read those as midnight
  # rather than failing to parse them
  dateonly <- grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", x)
  midnight <- c(ymdhm = " 00:00", ymdhms = " 00:00:00",
                timestamp = "T00:00:00+0000", ymd = "")[[format]]
  x[dateonly] <- paste0(x[dateonly], midnight)
  format_str=formats[format]

  if(is.na(lubridate))
    lubridate=requireNamespace('lubridate', quietly = TRUE)
  if(lubridate) {
    # lubridate is fussy about parsing and insists on character vectors
    x[is.na(x)]=NA_character_
    lubridate::fast_strptime(x, format_str, tz=tz, lt = FALSE)
  } else {
    strptime(x, format_str, tz=tz)
  }
}
