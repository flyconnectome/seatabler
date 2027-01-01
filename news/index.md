# Changelog

## seatabler (development version)

- Dates work with SeaTable 4 and later, which return date cells with the
  server’s zone offset (e.g. `+01:00` in London summer time). User date
  columns are read as UTC clock time, ignoring that offset; created and
  modified time columns (`_ctime`, `_mtime` and any you add) honour it,
  as they are true instants.
  [`seatable_update_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md)
  and
  [`seatable_append_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md)
  now send `POSIXct`/`POSIXlt` columns as zone-less UTC (just the
  calendar date for date-only columns) and `Date` columns as
  `YYYY-MM-DD`, so a time round-trips to the same instant whatever its
  time zone or the time of year. This also stops `NA` dates crashing
  uploads. See the new “Dates and times” section in
  [`?seatable_query`](https://flyconnectome.github.io/seatabler/reference/seatable_query.md).
- [`seatable_query()`](https://flyconnectome.github.io/seatabler/reference/seatable_query.md)
  joins the pages of a paginated read before converting them to R,
  rather than after. Converting each page separately could silently turn
  whole numbers of 2^53 or more into garbage (e.g. 2^53 read back as
  about 4.45e-308), when a column had such values on one page and a
  blank or smaller values on another. Pages on which every selected cell
  is blank no longer lose their rows, and whole numbers of 2^53 or more
  are no longer rounded when there are blanks in the same column.
- [`seatable_list_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_list_rows.md)
  uses the same code to join its pages, so it also keeps whole numbers
  of 2^53 or more exact when there are blanks in the column.
- Blank cells in list columns other than multiple-select ones
  (collaborators, images, files, links, geolocations) always read as
  `NA`. They could come back as the text `"NaN"`.
- Round numbers in text, formula and link-formula columns are written
  out in full. Some came back in scientific notation, e.g. 100000 as
  `"1e+05"`.
- Blanks among the numbers of a formula or text column read as `NA`.
  They used to come back as the text `"NaN"`.
- Date columns that mix cells with and without a time of day read the
  latter as midnight UTC. They used to become `NA`.
- [`seatable_query()`](https://flyconnectome.github.io/seatabler/reference/seatable_query.md)
  no longer sends a one-row query after the first page to see whether
  there are more rows; it just asks for the next page. If that fails,
  the usual “partial result” warning is now given.

## seatabler 0.2.2

- Declare the minimum `nat.python` version in `DESCRIPTION`
  (`nat.python (>= 0.2.0)`). Since 0.2.0 seatabler has called
  [`nat.python::check_module()`](https://rdrr.io/pkg/nat.python/man/check_module.html)
  / `simple_python()`, which only exist in nat.python 0.2.0; an older
  nat.python installed cleanly and then failed at call time
  ([\#8](https://github.com/flyconnectome/seatabler/issues/8)).

## seatabler 0.2.1

- Restored the schema-aware result coercion that was dropped when
  `flytable_query` became `seatable_query`:
  [`nat.python::pandas2df()`](https://rdrr.io/pkg/nat.python/man/pandas2df.html)
  handles only the generic pandas -\> R conversion (and leaves
  multiple-select cells as list-columns, having no SeaTable schema), so
  `flytable2df()` / `flytable_fix_coltypes()` / `flytable_parse_date()`
  are ported over as internal `st_coerce_df()` and applied on every read
  path. This collapses multiple-select columns to character vectors and
  restores SeaTable column types (numbers, checkboxes, dates).
- [`seatable_query()`](https://flyconnectome.github.io/seatabler/reference/seatable_query.md)
  and
  [`seatable_list_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_list_rows.md)
  gain a `collapse_lists` argument (default `TRUE`, comma-joining;
  `FALSE` keeps list-columns; a string sets the separator); it also
  passes through
  [`seatable_list_selected()`](https://flyconnectome.github.io/seatabler/reference/seatable_list_selected.md).
- Restored the memoisation of
  [`seatable_columns()`](https://flyconnectome.github.io/seatabler/reference/seatable_columns.md)
  (schema cached for an hour, invalidated after schema mutations;
  `cached = FALSE` forces a refresh), which had been dropped, so
  paginated reads no longer refetch the schema per page. It now also
  carries the per-column `data` metadata, so date columns parse with
  their declared format and
  [`seatable_select_options()`](https://flyconnectome.github.io/seatabler/reference/seatable_select_options.md)
  reads option names from the cached schema rather than a fresh
  `get_metadata()` call.

## seatabler 0.2.0

First tagged release. A server-agnostic R client for SeaTable, factored
out of the seatable code embedded in fafbseg (and independently in
bancr).

### Connections

- First-class
  [`seatable_connection()`](https://flyconnectome.github.io/seatabler/reference/seatable_connection.md)
  objects carrying URL, token *environment variable name* (never the
  token value) and workspace, with
  [`default_connection()`](https://flyconnectome.github.io/seatabler/reference/default_connection.md)
  /
  [`set_default_connection()`](https://flyconnectome.github.io/seatabler/reference/set_default_connection.md)
  /
  [`with_connection()`](https://flyconnectome.github.io/seatabler/reference/with_connection.md)
  for a resolvable session default. Wrapper packages bind one connection
  so end users never pass URL/token/workspace triples.

### Core functionality

- Authentication by API token:
  [`seatable_module()`](https://flyconnectome.github.io/seatabler/reference/seatable_module.md),
  [`seatable_login()`](https://flyconnectome.github.io/seatabler/reference/seatable_login.md),
  [`seatable_generate_token()`](https://flyconnectome.github.io/seatabler/reference/seatable_login.md).
- Base/workspace/table resolution:
  [`seatable_base()`](https://flyconnectome.github.io/seatabler/reference/seatable_base.md),
  [`seatable_workspaces()`](https://flyconnectome.github.io/seatabler/reference/seatable_workspaces.md),
  [`seatable_workspace_id()`](https://flyconnectome.github.io/seatabler/reference/seatable_workspace_id.md),
  [`seatable_alltables()`](https://flyconnectome.github.io/seatabler/reference/seatable_alltables.md).
- Querying and reading:
  [`seatable_query()`](https://flyconnectome.github.io/seatabler/reference/seatable_query.md)
  (paginated),
  [`seatable_list_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_list_rows.md),
  [`seatable_list_selected()`](https://flyconnectome.github.io/seatabler/reference/seatable_list_selected.md)
  (generic, no ID coercion).
- Writing:
  [`seatable_update_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md),
  [`seatable_append_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_update_rows.md),
  [`seatable_delete_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_delete_rows.md),
  with big-data batching.
- Columns and schema:
  [`seatable_columns()`](https://flyconnectome.github.io/seatabler/reference/seatable_columns.md),
  `seatable_add_column(s)()`,
  [`seatable_delete_column()`](https://flyconnectome.github.io/seatabler/reference/seatable_delete_column.md),
  [`seatable_select_options()`](https://flyconnectome.github.io/seatabler/reference/seatable_select_options.md)
  /
  [`seatable_add_select_options()`](https://flyconnectome.github.io/seatabler/reference/seatable_select_options.md)
  for multi-select columns.
- Big-data archive/unarchive:
  [`seatable_archive_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_archive_rows.md),
  [`seatable_unarchive_rows()`](https://flyconnectome.github.io/seatabler/reference/seatable_archive_rows.md).
- Snapshot listing:
  [`seatable_snapshots()`](https://flyconnectome.github.io/seatabler/reference/seatable_snapshots.md).
- REST/JWT transport
  ([`seatable_rest()`](https://flyconnectome.github.io/seatabler/reference/seatable_rest.md),
  [`seatable_base_rest()`](https://flyconnectome.github.io/seatabler/reference/seatable_rest.md))
  behind the big-data and snapshot helpers, using httr2 against the
  api-gateway.

### Python

- Python environment management and pandas→R conversion are delegated to
  nat.python (`check_module()` / `simple_python()` / `pandas2df()`)
  rather than fafbseg, avoiding a dependency cycle. Provision in one
  step with
  `nat.python::simple_python("minimal", pkgs = "seatable_api")`.
