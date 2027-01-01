tidf <- data.frame(
  name = c("id", "label", "tags"),
  type = c("number", "text", "multiple-select"),
  rtype = c("numeric", "character", "character"),
  stringsAsFactors = FALSE)

test_that("st_coerce_df comma-joins multi-valued cells and NAs empties", {
  df <- data.frame(id = 1:3, stringsAsFactors = FALSE)
  df$tags <- list(c("a", "b"), "c", character(0))
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = TRUE)
  expect_equal(out$tags, c("a,b", "c", NA))
  expect_type(out$tags, "character")
})

test_that("st_coerce_df honours a custom separator", {
  df <- data.frame(id = 1L, stringsAsFactors = FALSE)
  df$tags <- list(c("a", "b"))
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = "; ")
  expect_equal(out$tags, "a; b")
})

test_that("st_coerce_df keeps list-columns when collapse = FALSE", {
  df <- data.frame(id = 1:2, stringsAsFactors = FALSE)
  df$tags <- list(c("a", "b"), "c")
  expect_warning(
    out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = FALSE),
    "cannot be vectorised")
  expect_true(is.list(out$tags))
})

test_that("st_coerce_df treats a scalar NA multi-select cell as empty", {
  # pandas fills a multiple-select column with float NaN for missing cells when
  # only some rows in a batch have a value -- that must read as empty, not "NaN".
  df <- data.frame(id = 1:2, stringsAsFactors = FALSE)
  df$tags <- list(c("a", "b"), NA)
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = TRUE)
  expect_equal(out$tags, c("a,b", NA))

  # the same goes for list columns that are not known to be multi-select
  out2 <- seatabler:::st_coerce_df(df, tidf = NULL, collapse = TRUE)
  expect_equal(out2$tags, c("a,b", NA))
})

test_that("st_coerce_df unlists an all-length-1 list column", {
  df <- data.frame(id = 1:3, stringsAsFactors = FALSE)
  df$tags <- list("a", "b", "c")
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = TRUE)
  expect_identical(out$tags, c("a", "b", "c"))
})

test_that("st_coerce_df maps length-0/1 columns to a char vector with NA", {
  df <- data.frame(id = 1:3, stringsAsFactors = FALSE)
  df$tags <- list("a", character(0), "c")
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = TRUE)
  expect_identical(out$tags, c("a", NA, "c"))
})

test_that("st_coerce_df leaves non-list columns untouched when types match", {
  df <- data.frame(id = 1:2, label = c("x", "y"), stringsAsFactors = FALSE)
  out <- seatabler:::st_coerce_df(df, tidf = tidf, collapse = TRUE)
  expect_identical(out$id, 1:2)
  expect_identical(out$label, c("x", "y"))
})

test_that("st_coerce_df applies SeaTable column types (fix_coltypes)", {
  # list_rows returns everything as strings; the schema restores R types
  df <- data.frame(n = c("1", "2", "3"), flag = c("True", "", "True"),
                   note = c("a", "b", "c"), stringsAsFactors = FALSE)
  tt <- data.frame(name = c("n", "flag", "note"),
                   type = c("number", "checkbox", "text"),
                   rtype = c("numeric", "logical", "character"),
                   stringsAsFactors = FALSE)
  out <- seatabler:::st_coerce_df(df, tidf = tt)
  expect_identical(out$n, c(1, 2, 3))
  expect_type(out$flag, "logical")
  expect_identical(out$note, c("a", "b", "c"))
})

test_that("st_coerce_df writes round numbers out in full as text", {
  tidf <- data.frame(name = "x", type = "formula", rtype = "character")
  x <- function(cells) {
    df <- data.frame(row = seq_along(cells))
    df$x <- cells
    st_coerce_df(df, tidf)$x
  }
  op <- options(scipen = 0)
  on.exit(options(op))
  expect_identical(x(c(100000, 3e9)), c("100000", "3000000000"))
  # list columns with one, at most one, or several values per cell
  expect_identical(x(list(100000, 3e9)), c("100000", "3000000000"))
  expect_identical(x(list(100000, NULL)), c("100000", NA))
  expect_identical(x(list(c(3e9, 100000), 5)), c("3000000000,100000", "5"))
  # the user's own setting is put back
  expect_identical(getOption("scipen"), 0L)
})

test_that("st_coerce_df reads a blank in a numeric column as NA in text", {
  tidf <- data.frame(name = c("x", "i"), type = "formula", rtype = "character")
  df <- data.frame(x = c(3, NaN, NA))
  df$i <- bit64::as.integer64(c("720575940621039145", NA, "5"))
  out <- st_coerce_df(df, tidf)
  expect_identical(out$x, c("3", NA, NA))
  expect_identical(out$i, c("720575940621039145", NA, "5"))
})

test_that("st_coerce_df parses timestamp columns to POSIXt", {
  df <- data.frame(`_mtime` = c("2021-06-23T07:01:00+00:00",
                                "2022-01-12T09:30:00+00:00"),
                   check.names = FALSE, stringsAsFactors = FALSE)
  tt <- data.frame(name = "_mtime", type = "mtime", rtype = "POSIXct",
                   stringsAsFactors = FALSE)
  out <- seatabler:::st_coerce_df(df, tidf = tt)
  expect_s3_class(out$`_mtime`, "POSIXt")
  expect_false(anyNA(out$`_mtime`))
})

test_that("st_coerce_df is a no-op on a zero-column frame", {
  df <- data.frame()
  expect_identical(seatabler:::st_coerce_df(df), df)
})

test_that("st_coerce_df leaves columns absent from the schema alone", {
  # e.g. a COUNT(_id) result column not present in tidf
  df <- data.frame(`COUNT(_id)` = 42L, check.names = FALSE)
  out <- seatabler:::st_coerce_df(df, tidf = tidf)
  expect_identical(out[["COUNT(_id)"]], 42L)
})

# ---- st_parse_date --------------------------------------------------------

sp <- function(...) seatabler:::st_parse_date(...)

test_that("st_parse_date uses the column's declared format", {
  # "YYYY-MM-DD HH:mm" -> date + time
  t <- sp("2021-06-23 07:01", colinfo = list(format = "YYYY-MM-DD HH:mm"))
  expect_s3_class(t, "POSIXt")
  expect_identical(format(t, tz = "UTC"), "2021-06-23 07:01:00")
  # "YYYY-MM-DD" -> date only
  d <- sp("2021-06-23", colinfo = list(format = "YYYY-MM-DD"))
  expect_s3_class(d, "POSIXt")
  expect_identical(format(d, tz = "UTC"), "2021-06-23")
})

test_that("st_parse_date warns and passes through an unrecognised format", {
  expect_warning(out <- sp("x", colinfo = list(format = "DD/MM/YYYY")),
                 "Unrecognised date format")
  expect_identical(out, "x")
})

test_that("st_parse_date guesses the format from the values", {
  # bare date
  expect_identical(format(sp("2021-06-23"), tz = "UTC"), "2021-06-23")
  # ISO with a trailing Z (GMT) -> strips Z/T and parses to the second
  expect_identical(format(sp("2022-01-12T09:30:00Z"), tz = "UTC"),
                   "2022-01-12 09:30:00")
  # ISO with a numeric offset (T but no Z) -> timestamp format with %z
  expect_identical(format(sp("2021-06-23T07:01:00+00:00"), tz = "UTC"),
                   "2021-06-23 07:01:00")
  # space-separated to the minute
  expect_identical(format(sp("2021-06-23 07:01"), tz = "UTC"),
                   "2021-06-23 07:01:00")
})

test_that("st_parse_date warns on empty and unparseable columns", {
  expect_warning(out <- sp(c(NA, "")), "cannot parse empty date column")
  expect_identical(out, c(NA, ""))
  expect_warning(out2 <- sp(c("foo", "bar")), "Unrecognised date format")
  expect_identical(out2, c("foo", "bar"))
})

test_that("st_parse_date has a base-R fallback when lubridate is off", {
  # lubridate = FALSE forces strptime; the tz colon is stripped for %z
  out <- sp("2021-06-23T07:01:00+00:00", lubridate = FALSE)
  expect_s3_class(out, "POSIXt")
  expect_identical(format(out, tz = "UTC"), "2021-06-23 07:01:00")
})
