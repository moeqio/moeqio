#!/usr/bin/env bash
set -euo pipefail
usage() { printf 'Usage: %s {task|loopback|import|metrics|outbox|json}\n' "$0"; }
if [[ $# == 1 && $1 == --help ]]; then usage; exit 0; fi
case ${1-}:$# in task:1|loopback:1|import:1|metrics:1|outbox:1|json:1) ;; *) usage >&2; exit 2 ;; esac
cd -- "$(dirname -- "$0")/../.."
repo=$PWD
mojo=$repo/tools/mojo_env/mojo
[[ -x $mojo ]] || { printf 'Missing %s (Mojo 1.3.0)\n' "$mojo" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd -- "$tmp"
export TMPDIR=$PWD XDG_CACHE_HOME=$PWD/cache
compile_c() { cc -O2 -c "$repo/$1" -o "$2"; }
build() { timeout -k 5 120 "$mojo" build -O0 -I "$repo" "$repo/$1" "${@:2}" -o "$PWD/demo"; }
run() { timeout -k 1 10 ./demo "$@"; }
case $1 in
  task)
    compile_c backends/linux/task.c task.o
    build examples/task_cli.mojo -Xlinker "$PWD/task.o"
    run >actual
    printf '%s\n' 'PASS capacity-one FIFO and close/drain' \
      'PASS rejected send retained after sibling failure' \
      'PASS scope reported failure after sibling cleanup' >expected
    diff -u expected actual
    cat actual
    build examples/child_exit/main.mojo -Xlinker "$PWD/task.o"
    run
    printf 'PASS child exit: C delivered to B after confirmation of A\n'
    ;;
  loopback)
    compile_c backends/linux/task.c task.o
    compile_c backends/linux/loop_socket.c net.o
    build examples/night_web/serve_two.mojo -I "$repo/examples/night_web" \
      -Xlinker "$PWD/task.o" -Xlinker "$PWD/net.o"
    cc -Wall -Wextra -Werror -O2 "$repo/tools/local_demo/two_clients.c" -o clients
    ./clients "$PWD/demo"
    ;;
  import)
    cc -Wall -Wextra -Werror -O2 "$repo/tools/local_demo/rows.c" -lsqlite3 -o rows
    compile_c backends/sqlite/bind.c bind.o
    build examples/offline_import/main.mojo -Xlinker "$PWD/bind.o" -Xlinker -lsqlite3
    printf '\000\000\000\003a=1\000\000\000\003b=2' >records
    run records example.db
    ./rows example.db
    ;;
  outbox)
    cc -Wall -Wextra -Werror -O2 "$repo/tools/local_demo/rows.c" -lsqlite3 -o rows
    compile_c backends/sqlite/bind.c bind.o
    for cli in produce relay; do
      build "examples/local_outbox/$cli.mojo" -Xlinker "$PWD/bind.o" -Xlinker -lsqlite3
      mv demo "$cli"
    done
    build examples/outbox_report/main.mojo -Xlinker -lsqlite3
    snapshot() {
      run source.db >status.html
      grep -oF "Orders: 1; Outbox: 1; Pending: $1" status.html
      grep -oF "<td>order-7</td><td>created</td><td>$2</td>" status.html
    }
    sink_row() {
      ./rows sink.db
    }
    timeout 10 ./produce source.db order-7 created
    snapshot 1 Pending
    rc=0
    timeout 10 ./relay source.db sink.db --exit-after-sink-commit || rc=$?
    [[ $rc == 75 ]] || { printf 'expected interrupted relay exit 75, got %s\n' "$rc" >&2; exit 1; }
    printf 'relay exit: %s\n' "$rc"
    snapshot 1 Pending
    sink_row
    timeout 10 ./relay source.db sink.db
    snapshot 0 Delivered
    sink_row
    ;;
  json)
    build examples/json_check/main.mojo
    printf '%s\n' '{"message":"雪"}' >valid.json
    run valid.json 64 1 >actual
    printf 'OK\n' >expected
    diff -u expected actual
    cat actual
    printf '"\377"' >invalid.json
    rc=0
    run invalid.json 64 1 >actual 2>diagnostic || rc=$?
    [[ $rc == 1 && ! -s actual ]] || { printf 'unexpected rejection result: exit %s\n' "$rc" >&2; exit 1; }
    grep -F 'invalid UTF-8 lead' diagnostic
    ;;
  metrics)
    build examples/metrics/batch.mojo
    : >empty
    printf 'A\000B\377' >binary
    run empty binary >actual
    printf '%s\n' 'files result=nonempty 1' 'files result=empty 1' 'bytes source=file 4' >expected
    diff -u expected actual
    cat actual
    ;;
esac