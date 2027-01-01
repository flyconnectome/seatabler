# SQL query with transparent pagination.
#
# Vertical slice ported from fafbseg::flytable_query, generalised to take a
# connection. The pagination logic is carried over verbatim (it was recently
# hardened for servers whose per-call SQL row cap is unknown). The pandas -> R
# conversion is delegated to nat.python::pandas2df, which recovers 64-bit ids as
# bit64 integers, flattens scalar object columns and turns datetimes into
# POSIXct. Multiple-select columns come back from pandas2df as list-columns
# (it has no SeaTable schema to collapse them); st_coerce_lists() finishes the
# job here.

#' Run a SQL query against a SeaTable server
#'
#' @param sql A single SQL `SELECT` statement. The table name is parsed from the
#'   `FROM` clause.
#' @param con A [seatable_connection].
#' @param limit Maximum rows to return. The default fetches all rows,
#'   paginating as needed.
#' @param base Optional base name or `Base` object; discovered from the table
#'   name when `NULL`.
#' @param python If `TRUE`, return the raw pandas `DataFrame` instead of an R
#'   `data.frame`.
#' @param convert Passed to the SeaTable Python `query` call.
#' @param paginate Whether to page through large results automatically
#'   (default `TRUE`). SeaTable's SQL endpoint silently caps a single call at a
#'   server-specific maximum; pagination returns the full result.
#' @param chunksize Advanced: force `LIMIT`/`OFFSET` paging in fixed windows of
#'   this size. The default `NULL` auto-detects the server's per-call cap.
#' @param collapse_lists Whether to collapse multiple-select (and other list)
#'   columns into simple character vectors. The default `TRUE` comma-joins
#'   multi-valued cells; `FALSE` keeps them as list-columns. A string is used as
#'   the separator instead of `","`.
#' @param retries Number of times to retry a page that fails because the server
#'   is rate-limiting us (HTTP 429), with exponential backoff between attempts.
#'   Long paginated reads are the usual way to hit a quota, and losing the whole
#'   read to one throttled page is expensive. Set to `0` to fail fast.
#' @param progress Whether to report each page of a paginated read as it
#'   arrives. Defaults to `TRUE` in an interactive session. Reading a large
#'   table takes minutes, and silence is hard to distinguish from a hang.
#' @return An R `data.frame` (or a pandas `DataFrame` when `python = TRUE`). If
#'   a paginated read stops early because a page kept failing, the rows read so
#'   far are returned along with a warning saying where it stopped, rather than
#'   throwing away a read that may have taken minutes.
#' @section Dates and times: seatabler treats every date you store in SeaTable
#'   as a UTC time. Date columns come back as `POSIXct` in UTC, and a time you
#'   write comes back as the same instant whatever the time of year.
#'
#'   * **Reading date columns.** A date cell holds a clock time with no time
#'     zone. SeaTable 4 and later add the offset of the server's own zone to
#'     each value returned. FlyTable uses UK time, so it returns e.g.
#'     `2025-07-15T12:00:00+01:00` in summer and `2025-01-15T12:00:00Z` in
#'     winter; `cloud.seatable.io` uses German time (`+02:00` and `+01:00`).
#'     That offset is ignored: the clock digits are read as UTC, so all of these
#'     read back as 12:00 UTC. Date-only columns read back as midnight UTC on
#'     the stored day.
#'   * **System columns.** `_ctime` and `_mtime` are set by the server at the
#'     moment a row is created or changed, so their offset is honoured and they
#'     are true UTC instants. The same goes for created time and last modified
#'     time columns that you add under your own names.
#'   * **Writing.** [seatable_update_rows()] and [seatable_append_rows()]
#'     convert `POSIXct` and `POSIXlt` columns to UTC and send them without a
#'     zone, so a time in any time zone is stored as its UTC clock time. `Date`
#'     columns are sent as `YYYY-MM-DD`, and so are times written to a date-only
#'     column, which keep the calendar date shown in their own time zone.
#'     Character columns are sent as they are:
#'     write them as UTC with no zone, e.g. `"2025-07-15 11:00:00"`. Do not add
#'     `Z` or an offset, because the server converts such values to its own
#'     zone, so they would read back wrong by that zone's offset from UTC: an
#'     hour in summer for a UK server, one or two hours for a German one.
#'   * **Web interface.** Times typed into the SeaTable web page are stored as
#'     typed, so enter them in UTC, not in local summer time.
#'
#'   Two limits remain. Date columns store minutes at most, so seconds are
#'   dropped. And a UTC time that falls in the hour skipped when the server's
#'   zone moves its clocks forward (01:00–01:59 UTC on the last Sunday in March
#'   for London) does not exist as a local clock time, so the server stores it
#'   an hour later.
#' @export
#' @examples
#' \dontrun{
#' con <- seatable_connection("https://cloud.seatable.io/",
#'                            token_envvar = "BANCTABLE_TOKEN",
#'                            workspace_id = "57832")
#' seatable_query("SELECT * FROM banc_meta", con = con)
#' }
seatable_query <- function(sql, con = default_connection(),
                           limit = 100000L, base = NULL, python = FALSE,
                           convert = TRUE, paginate = TRUE, chunksize = NULL,
                           collapse_lists = TRUE, retries = 3L,
                           progress = interactive()) {
  con <- as_connection(con)
  checkmate::assert_character(sql, len = 1, pattern = "select", ignore.case = TRUE)
  res <- stringr::str_match(sql,
    stringr::regex("\\s+FROM\\s+[']{0,1}([^, ']+).*", ignore_case = TRUE))
  if (any(is.na(res)[, 2]))
    stop("Cannot identify a table name in your SQL statement.")
  table <- res[, 2]
  if (is.null(base)) {
    base <- try(seatable_base(table = table, con = con), silent = TRUE)
    if (inherits(base, "try-error"))
      stop("Inferred table '", table, "' from the SQL but could not connect to ",
           "a base containing it.")
  } else if (is.character(base)) {
    base <- seatable_base(base_name = base, con = con)
  }

  has_own_limit <- isTRUE(grepl("\\s+limit\\s+\\d+", sql, ignore.case = TRUE))
  if (!is.finite(limit)) limit <- .Machine$integer.max
  colinfo <- if (python) NULL else seatable_columns(table, base, con = con)

  run_one <- function(sqltext) {
    # The SDK does the HTTP itself, so a rate limit reaches us only as text on
    # Python's stderr; sniff for it and back off rather than losing the read.
    for (attempt in seq_len(max(1L, as.integer(retries) + 1L))) {
      pyout <- reticulate::py_capture_output(
        ll <- try(reticulate::py_call(base$query, sqltext, convert = convert),
                  silent = TRUE))
      if (!inherits(ll, "try-error")) break
      if (!is_rate_limit(pyout) || attempt > as.integer(retries)) {
        msg <- if (is_rate_limit(pyout))
          paste0("SeaTable is rate-limiting this query (HTTP 429) and ", retries,
                 " retries did not clear it. Check your quota on the server.\n",
                 pyout)
        else paste("No rows returned by seatable_query:", pyout, collapse = "\n")
        warning(msg)
        return(NULL)
      }
      backoff <- 2^(attempt - 1)
      message("Rate-limited by SeaTable; retrying in ", backoff, "s (attempt ",
              attempt, " of ", retries, ").")
      Sys.sleep(backoff)
    }
    pd <- reticulate::import("pandas")
    reticulate::py_capture_output(pdd <- reticulate::py_call(pd$DataFrame, ll))
    if (python) return(pdd)
    df <- nat.python::pandas2df(pdd)
    df <- st_coerce_df(df, tidf = colinfo, collapse = collapse_lists)
    fields <- sql2fields(sqltext)
    toorder <- if (length(fields) == 1 && fields == "*")
      intersect(colinfo$name, colnames(df)) else intersect(fields, colnames(df))
    df[c(toorder, setdiff(colnames(df), toorder))]
  }

  do_paginate <- isTRUE(paginate) && !python && !has_own_limit && is.finite(limit)
  if (!do_paginate) {
    sqltext <- if (!has_own_limit) paste(sql, "LIMIT", limit) else sql
    return(run_one(sqltext))
  }

  if (is.null(chunksize)) {
    guaranteed_cap <- 10000L
    page1 <- run_one(paste(sql, "LIMIT", limit, "OFFSET 0"))
    if (is.null(page1)) return(NULL)
    np1 <- nrow(page1)
    if (np1 >= limit || np1 < guaranteed_cap) return(page1)
    probe <- run_one(paste(sql, "LIMIT 1 OFFSET", np1))
    if (is.null(probe) || nrow(probe) == 0) return(page1)
    cap <- np1
    pages <- list(page1)
    offset <- np1
  } else {
    cap <- min(as.integer(chunksize), limit)
    pages <- list()
    offset <- 0L
  }

  repeat {
    remaining <- limit - offset
    if (remaining < 1) break
    ps <- min(cap, remaining)
    if (isTRUE(progress)) message("Reading from row ", offset, "...")
    page <- run_one(paste(sql, "LIMIT", ps, "OFFSET", offset))
    # A failed page is not the same as running out of rows. Keep what we have
    # -- re-reading a large table is expensive -- but say so, because silently
    # short data is worse than no data.
    if (is.null(page)) {
      warning("The read stopped early at row ", offset, ", so this is a ",
              "partial result: ", offset, " row(s) of up to ", limit,
              ". Re-run to try again, or raise `retries`.")
      break
    }
    if (nrow(page) == 0) break
    pages[[length(pages) + 1]] <- page
    offset <- offset + nrow(page)
    if (nrow(page) < ps) break
  }
  if (length(pages) == 0) return(NULL)
  if (isTRUE(progress)) message("Read ", offset, " rows.")
  out <- if (length(pages) == 1) pages[[1]] else {
    tt <- try(do.call(rbind, pages), silent = TRUE)
    if (inherits(tt, "try-error")) tt <- dplyr::bind_rows(pages)
    tt
  }
  if (nrow(out) > limit) out <- out[seq_len(limit), , drop = FALSE]
  out
}

# Parse the selected field names from a SELECT statement ("*" or a vector).
sql2fields <- function(sql) {
  fieldstring <- sub("SELECT\\s+(.+)\\s+FROM\\s+.+", "\\1", sql, ignore.case = TRUE)
  if (nchar(sql) == nchar(fieldstring)) return(character())
  trimws(scan(text = fieldstring, sep = ",", what = "", quiet = TRUE))
}

# Does this Python traceback look like a rate limit rather than a real error?
# A bare "429" is too weak -- it turns up in ids, counts and unrelated codes --
# so it only counts when it sits next to a status word or the "too many
# requests" phrase requests uses; "rate limit" on its own is unambiguous.
is_rate_limit <- function(pyout) {
  isTRUE(grepl(paste0("too many requests|rate.?limit|",
                      "(?:http|status|code|error)[^0-9]{0,6}429|",
                      "429[^0-9]{0,6}(?:too many|client error)"),
               paste(pyout, collapse = " "), ignore.case = TRUE, perl = TRUE))
}
