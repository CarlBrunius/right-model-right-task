# Runs every tests/test_*.R file and prints "<N> passed, <M> failed" (the line llm-relay reads).
# Run from the repo's top folder: Rscript tests/run_tests.R

passed <- 0L
failed <- 0L

# One test: `expr` must evaluate to TRUE; an error counts as a failure.
check <- function(name, expr) {
  ok <- tryCatch(isTRUE(expr), error = function(e) {
    message("error in '", name, "': ", conditionMessage(e))
    FALSE
  })
  if (ok) passed <<- passed + 1L else {
    failed <<- failed + 1L
    message("FAILED: ", name)
  }
}

for (f in list.files("R", pattern = "[.]R$", full.names = TRUE)) source(f)
for (f in list.files("tests", pattern = "^test_.*[.]R$", full.names = TRUE)) source(f, local = TRUE)

cat(sprintf("%d passed, %d failed\n", passed, failed))
quit(status = if (failed > 0L) 1L else 0L, save = "no")
