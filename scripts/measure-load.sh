#!/bin/bash
# Usage: scripts/measure-load.sh <pid> <seconds>
# Samples the process every 2 s and prints mean and max CPU % and max memory (RSS) in MB.
set -euo pipefail
pid=${1:?pid}; secs=${2:?seconds}
end=$((SECONDS + secs)); n=0; sum=0; max=0; rss=0
while (( SECONDS < end )); do
    line=$(ps -o %cpu=,rss= -p "$pid") || { echo "process $pid is gone" >&2; break; }
    read -r cpu kb <<<"$line"
    n=$((n + 1))
    sum=$(echo "$sum + $cpu" | bc); max=$(echo "if ($cpu > $max) $cpu else $max" | bc)
    (( kb > rss )) && rss=$kb
    sleep 2
done
(( n > 0 )) || exit 1
printf 'samples %d  mean CPU %.1f %%  max CPU %.1f %%  max memory %d MB\n' \
    "$n" "$(echo "$sum / $n" | bc -l)" "$max" $((rss / 1024))
