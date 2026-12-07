#!/bin/sh
# Capture every page and overlay of the gallery, one LÖVE process each, then exit.
#
#   tools/shots.sh                 # /tmp/ai-wright-*.png
#   tools/shots.sh /tmp/ai-wright-shots  # a prefix of your choosing
#
# Needs a display (X11 or Wayland via XWayland). The specs do not: `love . --spec` runs with
# no window at all.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-/tmp/ai-wright}

for page in 1 2 3 4 5 6 7 8; do
  love "$here" --page "$page" --shot "$out-page$page.png"
done

for demo in about new menu submenu context light select ime filedialog datepicker colorpicker bidi windows; do
  love "$here" --demo "$demo" --shot "$out-$demo.png"
done

echo "wrote $out-page*.png and $out-{about,new,menu,submenu,context,light,select,ime,filedialog,datepicker,colorpicker,bidi,windows}.png"
