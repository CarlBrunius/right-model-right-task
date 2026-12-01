# =============================================================================
# src/tests/test_environment.R -- environment.yml and conda.lock agree.
#
# conda.lock is generated from environment.yml by a Wave build, and nothing else
# ties the two: a pin changed in one and not re-locked would ship an environment
# that is not the one the file describes.
# =============================================================================

env  <- readLines("environment.yml", warn = FALSE)
lock <- readLines("conda.lock", warn = FALSE)
pins <- sub("^ *- *[a-z-]+::", "", grep("^ *- *[a-z-]+::[^=]+=", env, value = TRUE))
expect(length(pins) == 6L, paste("environment.yml pins its six packages:", paste(pins, collapse = " ")))
for (p in pins) {
  nv <- strsplit(p, "=", fixed = TRUE)[[1]]
  expect(any(grepl(paste0("/", nv[1], "-", nv[2], "-"), lock, fixed = TRUE)),
         paste0("conda.lock holds ", nv[1], " ", nv[2], ", as environment.yml pins it"))
}
