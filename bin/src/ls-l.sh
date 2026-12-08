#!/usr/bin/env bash
# Mostly duplicate the functionality of `ls -l` but using only stat and awk
# Just for funsies.
ls-l() {
  glob --gitignored --mute gstat --format="%b %B" '*' | gawk '{s+=$1} END {print "total " (s / (1024 / $2))}' && glob --gitignored --mute gstat --printf "%11A %4h %-10U %-8G %10s %y %N\n" '*' | gawk '{print $0 | "sort -k6,6 -k7,7"}'
}
