# Turning the pages of a paginated read into one data frame.
#
# Every read path hands its pages over as pandas DataFrames and converts them to
# R once, at the end. Converting page by page is unsafe, because a column's type
# depends on the values that happen to be on the page (an id column is integer64
# on one page, double on the next if that has a blank cell, and absent if it is
# all blank) and rbind() copies integer64 into a double column as raw bits.

# One page of rows, as returned by the SeaTable SDK (a Python list of dicts).
# Cells stay as the Python objects the server sent; st_join_pages() picks the
# column types once all the rows are there.
#' @noRd
st_rows2pandas <- function(rows) {
  pd <- reticulate::import("pandas")
  reticulate::py_call(pd$DataFrame, rows, dtype = "object")
}

# Join pages from st_rows2pandas() into one DataFrame with the dtypes pandas
# would infer from all the rows together. The exception is whole numbers with a
# blank among them: pandas makes those float64, which rounds from 2^53 upwards,
# so such columns become pandas' nullable Int64 instead. That fails for values
# too large for a 64-bit integer, in which case they stay as float64.
#' @noRd
st_join_pages <- function(pages) {
  pd <- reticulate::import("pandas")
  exact <- if (length(pages) == 1) pages[[1]] else
    reticulate::py_call(pd$concat, pages, ignore_index = TRUE)
  df <- reticulate::py_call(exact$infer_objects)
  floats <- reticulate::py_call(df$select_dtypes, "float64")
  largest <- reticulate::py_call(floats$abs)$max()
  for (col in names(which(largest >= 2^53))) {
    cells <- reticulate::py_get_item(exact, col)
    if (!identical(pd$api$types$infer_dtype(cells, skipna = TRUE), "integer"))
      next
    cells <- try(reticulate::py_call(cells$astype, "Int64"), silent = TRUE)
    if (!inherits(cells, "try-error")) reticulate::py_set_item(df, col, cells)
  }
  df
}

# Join pages and convert them to an R data.frame, applying the SeaTable schema.
# Columns come back in schema order for fields = "*", else in `fields` order;
# any others follow.
#' @noRd
st_pages2df <- function(pages, colinfo, fields = "*", collapse_lists = TRUE) {
  df <- nat.python::pandas2df(st_join_pages(pages))
  df <- st_coerce_df(df, tidf = colinfo, collapse = collapse_lists)
  if (identical(fields, "*")) fields <- colinfo$name
  toorder <- intersect(fields, colnames(df))
  df[c(toorder, setdiff(colnames(df), toorder))]
}
