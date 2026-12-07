#!/bin/sh
# Run a program that requires ai-wright without copying the library into the program permanently.
#
#   tools/run-program.sh programs/starter
#   tools/run-program.sh programs/starter --shot /tmp/starter.png
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
program=${1:?usage: run-program.sh PROGRAM_DIR [love args...]}
shift
stage=${TMPDIR:-/tmp}/ai-wright-run-$$
mkdir -p "$stage"
trap 'rm -rf "$stage"' EXIT INT TERM
cp -R "$here/modules" "$stage/modules"
cp -R "$program"/. "$stage/"
"${LOVE:-love}" "$stage" "$@"
status=$?
rm -rf "$stage"
exit $status
