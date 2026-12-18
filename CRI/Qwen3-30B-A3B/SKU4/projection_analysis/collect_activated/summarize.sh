#!/bin/bash
# Average nonzero "activated_experts N" entries in a server log. Tolerates worker
# prefixes such as "(Worker_TP0 pid=123) activated_experts 59"; all TP ranks print the same value.
awk '{ for (i = 1; i < NF; i++) if ($i == "activated_experts" && $(i+1) ~ /^[0-9]+$/) {
         v = $(i+1) + 0
         if (v > 0) { n++; s += v; if (n == 1 || v < lo) lo = v; if (v > hi) hi = v } else z++
         break } }
     END { if (!n) { print "No nonzero activated_experts entries found."; exit }
           printf "count: %d\nskipped_zero: %d\nmin: %.1f\nmax: %.1f\naverage: %.4f\n", n, z + 0, lo, hi, s / n }' "$1"
