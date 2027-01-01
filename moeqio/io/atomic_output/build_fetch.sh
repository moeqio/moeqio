#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../../.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
flags=()
for backend in task loop_socket loop_connect; do
    "${CC:-cc}" -std=c11 -Wall -Wextra -Werror -O"${OPT:-3}" -c "backends/linux/$backend.c" -o "$t/$backend.o"
    flags+=(-Xlinker "$t/$backend.o")
done
tools/mojo_env/mojo build -O"${OPT:-3}" -I . "${flags[@]}" programs/fetch.mojo -o "${1:?output binary path required}"
