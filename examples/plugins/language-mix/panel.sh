#!/bin/sh
# Reads the request's "files" list and totals files and lines per language. Uses only sh and awk.
tr '{' '\n' | awk -F'"' '
  /"path"/ { lang=""; lines=0
    for (i = 1; i <= NF; i++) { if ($i == "lang") lang = $(i+2); if ($i == "lines") { split($(i+1), a, /[:,}]/); lines = a[2] } }
    n[lang]++; l[lang] += lines }
  END {
    printf "{\"columns\":[\"Language\",\"Files\",\"Lines\"],\"rows\":["
    sep = ""
    for (k in n) { printf "%s[\"%s\",%d,%d]", sep, (k == "" ? "unknown" : k), n[k], l[k]; sep = "," }
    printf "]}"
  }'
