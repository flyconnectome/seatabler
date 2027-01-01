# Run a SQL query against a SeaTable server

Run a SQL query against a SeaTable server

## Usage

``` r
seatable_query(
  sql,
  con = default_connection(),
  limit = 100000L,
  base = NULL,
  python = FALSE,
  convert = TRUE,
  paginate = TRUE,
  chunksize = NULL,
  collapse_lists = TRUE,
  retries = 3L,
  progress = interactive()
)
```

## Arguments

- sql:

  A single SQL `SELECT` statement. The table name is parsed from the
  `FROM` clause.

- con:

  A
  [seatable_connection](https://flyconnectome.github.io/seatabler/reference/seatable_connection.md).

- limit:

  Maximum rows to return. The default fetches all rows, paginating as
  needed.

- base:

  Optional base name or `Base` object; discovered from the table name
  when `NULL`.

- python:

  If `TRUE`, return the raw pandas `DataFrame` instead of an R
  `data.frame`.

- convert:

  Passed to the SeaTable Python `query` call.

- paginate:

  Whether to page through large results automatically (default `TRUE`).
  SeaTable's SQL endpoint silently caps a single call at a
  server-specific maximum; pagination returns the full result.

- chunksize:

  Advanced: force `LIMIT`/`OFFSET` paging in fixed windows of this size.
  The default `NULL` auto-detects the server's per-call cap.

- collapse_lists:

  Whether to collapse multiple-select (and other list) columns into
  simple character vectors. The default `TRUE` comma-joins multi-valued
  cells; `FALSE` keeps them as list-columns. A string is used as the
  separator instead of `","`.

- retries:

  Number of times to retry a page that fails because the server is
  rate-limiting us (HTTP 429), with exponential backoff between
  attempts. Long paginated reads are the usual way to hit a quota, and
  losing the whole read to one throttled page is expensive. Set to `0`
  to fail fast.

- progress:

  Whether to report each page of a paginated read as it arrives.
  Defaults to `TRUE` in an interactive session. Reading a large table
  takes minutes, and silence is hard to distinguish from a hang.

## Value

An R `data.frame` (or a pandas `DataFrame` when `python = TRUE`). If a
paginated read stops early because a page kept failing, the rows read so
far are returned along with a warning saying where it stopped, rather
than throwing away a read that may have taken minutes.

## Dates and times

seatabler treats every date you store in SeaTable as a UTC time. Date
columns come back as `POSIXct` in UTC, and a time you write comes back
as the same instant whatever the time of year.

- **Reading date columns.** A date cell holds a clock time with no time
  zone. SeaTable 4 and later add the offset of the server's own zone to
  each value returned. FlyTable uses UK time, so it returns e.g.
  `2025-07-15T12:00:00+01:00` in summer and `2025-01-15T12:00:00Z` in
  winter; `cloud.seatable.io` uses German time (`+02:00` and `+01:00`).
  That offset is ignored: the clock digits are read as UTC, so all of
  these read back as 12:00 UTC. Date-only columns read back as midnight
  UTC on the stored day.

- **System columns.** `_ctime` and `_mtime` are set by the server at the
  moment a row is created or changed, so their offset is honoured and
  they are true UTC instants. The same goes for created time and last
  modified time columns that you add under your own names.

- **Writing.**
  [`seatable_update_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md)
  and
  [`seatable_append_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md)
  convert `POSIXct` and `POSIXlt` columns to UTC and send them without a
  zone, so a time in any time zone is stored as its UTC clock time.
  `Date` columns are sent as `YYYY-MM-DD`, and so are times written to a
  date-only column, which keep the calendar date shown in their own time
  zone. Character columns are sent as they are: write them as UTC with
  no zone, e.g. `"2025-07-15 11:00:00"`. Do not add `Z` or an offset,
  because the server converts such values to its own zone, so they would
  read back wrong by that zone's offset from UTC: an hour in summer for
  a UK server, one or two hours for a German one.

- **Web interface.** Times typed into the SeaTable web page are stored
  as typed, so enter them in UTC, not in local summer time.

Two limits remain. Date columns store minutes at most, so seconds are
dropped. And a UTC time that falls in the hour skipped when the server's
zone moves its clocks forward (01:00–01:59 UTC on the last Sunday in
March for London) does not exist as a local clock time, so the server
stores it an hour later.

## Examples

``` r
if (FALSE) { # \dontrun{
con <- seatable_connection("https://cloud.seatable.io/",
                           token_envvar = "BANCTABLE_TOKEN",
                           workspace_id = "57832")
seatable_query("SELECT * FROM banc_meta", con = con)
} # }
```
