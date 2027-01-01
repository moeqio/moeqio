#!/usr/bin/env bash
set -euo pipefail
allow=no
if [[ ${1-} == --private-mount ]]; then allow=yes; shift; fi
if [[ ${1-} == -- ]]; then shift; fi
(( $# )) || { echo 'usage: launch.sh [--private-mount] -- COMMAND ...' >&2; exit 2; }
view=$(mktemp -d)
trap 'rm -rf -- "$view"' EXIT
# Affinity is inherited by our child. Only map a dense, equal-size CPU view.
awk -v allow="$allow" '
FNR==NR && /^Cpus_allowed_list:/ {
 n=split($2,a,","); for(i=1;i<=n;i++) {
   split(a[i],r,"-"); for(j=r[1]+0;j<=(r[2]==""?r[1]:r[2])+0;j++) id[k++]=j
 }
}
FNR==NR {next}
/^processor[ \t]*:/ { if ($3 !~ /^[0-9]+$/ || seen[$3]++) exit 2; if ($3!=count++) bad=1; $0="processor\t: "id[$3] }
{print}
END {
 if (!k || !count) exit 2
 for (i=0;i<k;i++) if (!seen[id[i]]) mismatch=1
 if (mismatch && (bad || k!=count || allow!="yes")) exit 2
 if (mismatch) print "private" > "/dev/stderr"
}' /proc/self/status /proc/cpuinfo >"$view/cpuinfo" 2>"$view/mode" || {
  echo 'CPU IDs inconsistent: use a consistent host or --private-mount for dense LXC mapping' >&2; exit 1; }
if [[ -s $view/mode ]]; then
  unshare --mount --propagation private -- sh -ec 'mount -n --bind "$1" /proc/cpuinfo; shift; exec "$@"' sh "$view/cpuinfo" "$@"
else
  rm -rf -- "$view"; trap - EXIT; exec "$@"
fi
