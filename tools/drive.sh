#!/bin/sh
# Run a JSON plan against the gallery. The plan names its own report and screenshots.
#
#   tools/drive.sh plans/tour.json
#   tools/drive.sh my-plan.json
#
# The window opens for the length of the plan, then exits with the plan's verdict: 0 if every
# step passed, 1 if one failed, 2 if the plan itself could not be read.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
plan=${1:?usage: tools/drive.sh PLAN.json}
[ -f "$plan" ] || { echo "no such plan: $plan" >&2; exit 2; }

exec love "$here" --drive "$plan"
