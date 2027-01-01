# Is the seatable_api Python package importable? Tests that touch the SDK are
# skipped without it, so the suite still runs on a machine with no Python.
seatable_api_available <- function() {
  requireNamespace("reticulate", quietly = TRUE) &&
    !inherits(try(reticulate::import("seatable_api"), silent = TRUE), "try-error")
}

pandas_available <- function() {
  requireNamespace("reticulate", quietly = TRUE) &&
    isTRUE(try(reticulate::py_module_available("pandas"), silent = TRUE))
}

# A stand-in for the SDK's Base object, for testing paginated reads offline.
# `rows` is a JSON array of objects, which reaches the package as the same Python
# dicts the SDK gets from a server response. `cap` mimics the server's own limit
# on rows per call; `fail_at` makes the query at that offset fail. The SQL or
# row offsets requested are recorded in `calls`.
fake_base <- function(rows, cap = NULL, fail_at = NULL) {
  main <- reticulate::py_run_string(local = TRUE, convert = FALSE, "
class FakeBase:
    def __init__(self, rows, cap=None, fail_at=None):
        import json
        self.rows, self.cap, self.fail_at = json.loads(rows), cap, fail_at
        self.calls = []
    def page(self, start, n):
        if self.cap is not None: n = min(n, int(self.cap))
        return self.rows[start:start + n]
    def query(self, sql, convert=True):
        import re
        self.calls.append(sql)
        limit, offset = re.search(r'LIMIT (\\d+)(?: OFFSET (\\d+))?$', sql).groups()
        offset = int(offset or 0)
        if self.fail_at is not None and offset == int(self.fail_at):
            raise Exception('server error')
        return self.page(offset, int(limit))
    def list_rows(self, table_name, view_name=None, order_by=None, desc=False,
                  start=0, limit=None):
        self.calls.append(start)
        return self.page(start, limit)
")
  main$FakeBase(rows, cap, fail_at)
}

# A schema as returned by seatable_columns(), from name = "seatable type" pairs.
fake_schema <- function(...) {
  type <- c(...)
  rtype <- c(number = "numeric", checkbox = "logical", date = "POSIXct")[type]
  rtype[is.na(rtype)] <- "character"
  res <- data.frame(name = names(type), type = unname(type),
                    rtype = unname(rtype))
  res$data <- rep(list(NULL), nrow(res))
  res
}
