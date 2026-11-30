# Small statistics helpers.

# Trimmed mean of `x`: drops the fraction `trim` of observations from each end before averaging.
trim_mean <- function(x, trim = 0.1) {
  if (trim < 0 || trim >= 0.5) trim <- 0
  mean(x, trim = trim)
}
