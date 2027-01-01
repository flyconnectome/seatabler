# Offline tests for paginated reads, run through the public functions against a
# fake base. With `chunksize = 2` each pair of rows is one page, so a column's
# cells can be arranged to look different from page to page.

read_fake <- function(rows, schema, reader = c("query", "list_rows"), ...,
                      sql = "SELECT * FROM t", chunksize = 2L) {
  con <- seatable_connection(url = "https://example.com/",
                             token_envvar = "NO_TOKEN")
  base <- if (is.character(rows)) fake_base(rows) else rows
  testthat::with_mocked_bindings(
    seatable_columns = function(...) schema,
    if (identical(match.arg(reader), "query"))
      seatable_query(sql, con = con, base = base, chunksize = chunksize,
                     progress = FALSE, ...)
    else
      seatable_list_rows("t", con = con, base = base, chunksize = chunksize, ...)
  )
}

for (reader in c("query", "list_rows")) {
  test_that(paste(reader, "keeps large whole numbers exact across pages"), {
    skip_if_not(pandas_available(), "pandas not available")
    num <- fake_schema(n = "number")
    a <- "720575940621039145"
    b <- "720575940621039157"

    # alone, each of these pages would give a different column type: double,
    # integer64, logical
    df <- read_fake(sprintf('[{"n":5},{"n":null},{"n":%s},{"n":%s},{"n":null}]',
                            a, b), num, reader)
    expect_true(bit64::is.integer64(df$n))
    expect_identical(as.character(df$n), c("5", NA, a, b, NA))

    # a blank on the same page as a large value
    df <- read_fake(sprintf('[{"n":%s},{"n":null},{"n":%s},{}]', b, a), num,
                    reader)
    expect_true(bit64::is.integer64(df$n))
    expect_identical(as.character(df$n), c(b, NA, a, NA))

    # the largest value integer64 can hold
    df <- read_fake('[{"n":9223372036854775807},{"n":1},{"n":null}]', num,
                    reader)
    expect_identical(as.character(df$n), c("9223372036854775807", "1", NA))

    # no blanks at all
    df <- read_fake(sprintf('[{"n":%s},{"n":1},{"n":-%s}]', b, a), num, reader)
    expect_identical(as.character(df$n), c(b, "1", paste0("-", a)))
  })

  test_that(paste(reader, "gives doubles when integer64 cannot hold a column"), {
    skip_if_not(pandas_available(), "pandas not available")
    num <- fake_schema(n = "number")
    df <- read_fake('[{"n":18000000000000000001},{"n":null},{"n":1}]', num,
                    reader)
    expect_identical(df$n, c(1.8e19, NaN, 1))
    # a fraction: the whole numbers are rounded to the nearest double
    df <- read_fake('[{"n":720575940621039145},{"n":null},{"n":0.5}]', num,
                    reader)
    expect_identical(format(df$n, digits = 18, trim = TRUE)[1],
                     "720575940621039104.0")
    expect_identical(df$n[2:3], c(NaN, 0.5))
  })

  test_that(paste(reader, "keeps rows from pages with no cells set"), {
    skip_if_not(pandas_available(), "pandas not available")
    txt <- fake_schema(s = "text")
    df <- read_fake('[{"s":"a"},{"s":"b"},{},{},{"s":"c"}]', txt, reader)
    expect_identical(df$s, c("a", "b", NA, NA, "c"))
    df <- read_fake('[{},{},{"s":"c"}]', txt, reader)
    expect_identical(df$s, c(NA, NA, "c"))
  })

  test_that(paste(reader, "gives the same result however rows are paged"), {
    skip_if_not(pandas_available(), "pandas not available")
    schema <- fake_schema(id = "number", frac = "number", ok = "checkbox",
                          s = "text", tags = "multiple-select",
                          late = "text", none = "number")
    rows <- '[
      {"id":1, "frac":0.5, "ok":true, "s":"007", "tags":["x"],     "none":null},
      {"id":2, "frac":3,   "ok":null, "s":null,  "tags":["y"],     "none":null},
      {"id":3, "frac":4,   "ok":false,"s":"b",   "tags":["x","y"], "none":null},
      {"id":4, "frac":5,   "ok":true, "s":"c",   "late":"z",       "none":null},
      {"id":5, "frac":null,"ok":true, "s":"d",   "tags":[],        "none":null}]'
    for (collapse in c(TRUE, FALSE)) {
      whole <- read_fake(rows, schema, reader, chunksize = 100L,
                         collapse_lists = collapse) |> suppressWarnings()
      expect_named(whole, schema$name)
      expect_identical(nrow(whole), 5L)
      for (chunksize in 1:3)
        expect_identical(
          suppressWarnings(read_fake(rows, schema, reader, chunksize = chunksize,
                                     collapse_lists = collapse)),
          whole)
    }
    whole <- read_fake(rows, schema, reader)
    expect_identical(whole$id, 1:5)
    expect_identical(whole$frac, c(0.5, 3, 4, 5, NaN))
    expect_identical(whole$s, c("007", NA, "b", "c", "d"))
    expect_identical(whole$tags, c("x", "y", "x,y", NA, NA))
    expect_identical(whole$late, c(NA, NA, NA, "z", NA))
  })

  test_that(paste(reader, "respects limit when paging"), {
    skip_if_not(pandas_available(), "pandas not available")
    rows <- '[{"n":1},{"n":2},{"n":3},{"n":4},{"n":5}]'
    df <- read_fake(rows, fake_schema(n = "number"), reader, limit = 3L)
    expect_identical(df$n, 1:3)
  })
}

test_that("blank cells in list and object columns are NA, not \"NaN\"", {
  skip_if_not(pandas_available(), "pandas not available")
  schema <- fake_schema(who = "collaborator", pic = "image", at = "geolocation",
                        t = "text")
  rows <- '[{"t":"a", "who":["x","y"], "pic":["u1"], "at":{"lng":1,"lat":2}},
            {"t":"b", "who":["x"],     "pic":["u2"], "at":{"lng":3,"lat":4}},
            {"t":"c"}, {"t":"d"}]'
  for (reader in c("query", "list_rows")) for (chunksize in c(2L, 10L)) {
    df <- read_fake(rows, schema, reader, chunksize = chunksize)
    expect_identical(df$who, c("x,y", "x", NA, NA))
    expect_identical(df$pic, c("u1", "u2", NA, NA))
    expect_identical(df$at, c("1,2", "3,4", NA, NA))
  }
})

test_that("a date column can mix cells with and without a time", {
  skip_if_not(pandas_available(), "pandas not available")
  rows <- '[{"d":"2024-01-02"},{"d":null},{"d":"2024-01-02 10:30"},
            {"d":"2024-01-03"}]'
  expected <- as.POSIXct(c("2024-01-02 00:00", NA, "2024-01-02 10:30",
                           "2024-01-03 00:00"), tz = "UTC")
  schema <- fake_schema(d = "date")
  expect_equal(read_fake(rows, schema)$d, expected)
  schema$data <- list(list(format = "YYYY-MM-DD HH:mm"))
  expect_equal(read_fake(rows, schema)$d, expected)
})

test_that("seatable_query keeps selected columns in order, including aliases", {
  skip_if_not(pandas_available(), "pandas not available")
  # `b` is an alias, so it has no schema entry to fix its type afterwards
  rows <- '[{"a":"x","b":null},{"a":"y","b":null},
            {"a":"z","b":720575940621039145},{"a":"w","b":5}]'
  df <- read_fake(rows, fake_schema(a = "text", n = "number"),
                  sql = "SELECT b, a FROM t")
  expect_named(df, c("b", "a"))
  expect_true(bit64::is.integer64(df$b))
  expect_identical(as.character(df$b), c(NA, NA, "720575940621039145", "5"))
})

test_that("seatable_query returns the rows it has when a page fails", {
  skip_if_not(pandas_available(), "pandas not available")
  base <- fake_base('[{"n":1},{"n":2},{"n":3},{"n":4}]', fail_at = 2)
  expect_warning(
    expect_warning(
      df <- read_fake(base, fake_schema(n = "number"), retries = 0L),
      "No rows returned"),
    "partial result: 2 row")
  expect_identical(df$n, 1:2)
})

test_that("seatable_query finds the server's own cap on rows per call", {
  skip_if_not(pandas_available(), "pandas not available")
  rows <- function(n) paste0("[", paste0('{"n":', seq_len(n), "}",
                                         collapse = ","), "]")
  num <- fake_schema(n = "number")
  for (n in c(25000L, 20000L, 10000L, 9999L)) {
    df <- read_fake(fake_base(rows(n), cap = 10000), num, chunksize = NULL)
    expect_identical(df$n, seq_len(n))
  }
  df <- read_fake(fake_base(rows(25000L), cap = 10000), num, chunksize = NULL,
                  limit = 12000L)
  expect_identical(df$n, seq_len(12000L))
})

test_that("seatable_query asks for no more pages than it needs", {
  skip_if_not(pandas_available(), "pandas not available")
  rows <- paste0("[", paste(rep('{"n":1}', 20000), collapse = ","), "]")
  offsets <- function(base, ...) {
    read_fake(base, fake_schema(n = "number"), chunksize = NULL, ...)
    sub(".* OFFSET ", "", reticulate::py_to_r(base$calls))
  }
  expect_identical(offsets(fake_base(rows, cap = 15000)), c("0", "15000"))
  expect_identical(offsets(fake_base(rows, cap = 10000)),
                   c("0", "10000", "20000"))
  expect_identical(offsets(fake_base(rows, cap = 15000), limit = 15000L), "0")
})

test_that("seatable_query says so when the second page fails", {
  skip_if_not(pandas_available(), "pandas not available")
  rows <- paste0("[", paste(rep('{"n":1}', 20000), collapse = ","), "]")
  base <- fake_base(rows, cap = 15000, fail_at = 15000)
  expect_warning(
    expect_warning(
      df <- read_fake(base, fake_schema(n = "number"), chunksize = NULL,
                      retries = 0L),
      "No rows returned"),
    "partial result: 15000 row")
  expect_identical(nrow(df), 15000L)
})

test_that("python = TRUE returns a pandas DataFrame with inferred types", {
  skip_if_not(pandas_available(), "pandas not available")
  rows <- '[{"i":1,"f":0.5,"g":5},{"i":2,"f":1,"g":null},{"i":3,"f":2,"g":6}]'
  schema <- fake_schema(i = "number", f = "number", g = "number")
  for (reader in c("query", "list_rows")) {
    pdd <- read_fake(rows, schema, reader, python = TRUE)
    expect_s3_class(pdd, "pandas.core.frame.DataFrame")
    # results of its methods and attributes convert to R automatically
    expect_identical(pdd$shape, list(3L, 3L))
    dtype <- function(x) reticulate::py_get_item(pdd, x)$dtype$name
    expect_identical(vapply(c("i", "f", "g"), dtype, ""),
                     c(i = "int64", f = "float64", g = "float64"))
  }
  expect_identical(
    reticulate::py_len(read_fake("[]", schema, "list_rows", python = TRUE)), 0L)
})
