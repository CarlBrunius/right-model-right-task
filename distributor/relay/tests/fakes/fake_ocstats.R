# Fake `node oc_stats.mjs`, started through RELAY_FAKE_OCSTATS (never the real reader, which opens opencode's own
# database). Arguments as the relay passes them: <dir> <t0_ms> <report_out> <outside_regex> [session].
# It reads what fake_opencode.R left in <RELAY_FAKE_OC_SCENARIO>.last, writes the report file, prints the nine
# tab-separated columns (session turns input output reasoning cache_read finish outside guard_blocks), and appends
# its own arguments to <scenario>.statsargs (one line per call: the five arguments, tab-separated).

args <- commandArgs(trailingOnly = TRUE)
scen <- Sys.getenv("RELAY_FAKE_OC_SCENARIO")
if (!nzchar(scen) || length(args) < 4L) { cat("fake_ocstats: bad call\n"); quit(status = 3) }
cat(paste(c(args[1:4], if (length(args) >= 5L) args[5] else ""), collapse = "\t"), "\n", sep = "",
    file = paste0(scen, ".statsargs"), append = TRUE)

last <- paste0(scen, ".last")
kv <- if (file.exists(last)) strsplit(readLines(last, warn = FALSE), "\t", fixed = TRUE) else list()
st <- stats::setNames(vapply(kv, function(x) if (length(x) >= 2L) x[2] else "", ""), vapply(kv, `[`, "", 1L))
get <- function(k) if (k %in% names(st)) st[[k]] else ""

if (!length(kv) || identical(get("nostats"), "1")) {
  writeBin(raw(), args[3])
  cat(paste(c(rep("?", 6), "no_session", "?", "?"), collapse = "\t"), "\n", sep = "")
  quit(status = 0)
}
report <- gsub("\\n", "\n", get("report"), fixed = TRUE)
writeBin(charToRaw(report), args[3])
cat(paste(c(get("session"), 1, 100, 10, 0, 0, if (nzchar(report)) "stop" else "-", get("outside"), get("guard")),
          collapse = "\t"), "\n", sep = "")
