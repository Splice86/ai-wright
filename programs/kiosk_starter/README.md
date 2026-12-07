# ai-wright kiosk starter

A full-screen touch panel with one big button. `modules/kiosk` fills the display, hides the cursor for
fingers, dims after 2 minutes and blanks after 10 without a touch, and refuses to quit unless an admin taps
the top-left corner five times within three seconds and types the PIN (`2468`: change it in `main.lua`).

<!-- toolkit only -->
`tools/new-program.sh --kind kiosk NAME` makes a project from it, with `modules/core`, `modules/kiosk` and the
kiosk's tools (`tools/kiosk-run.sh`, `tools/kiosk-install.sh`, `tools/kiosk-gen/`) beside it.
<!-- /toolkit only -->

```sh
love .                       # run it (in the toolkit repository: love programs/kiosk_starter)
love . --test                # every suite on worker threads, no window
love . --shot /abs/out.png   # one frame, then exit (the kiosk leaves automated runs alone)
love . --drive plan.json     # the critical path: a finger presses the button, the count follows
tools/kiosk-run.sh "$PWD"    # supervised: restarted after a crash or a hang
tools/kiosk-install.sh "$PWD"   # prints the systemd unit and the autostart entry; changes nothing
```

A development run (`love .` with the dev platform present) is not locked, so it can be quit as usual; a packaged
build, or one started by the generated unit, is.

| File | What |
|---|---|
| `main.lua` | the host adapter: the kiosk's settings (display, idle, admin corner, PIN), the shell, the dev layer |
| `modules/program/ui.lua` | the one screen: the button `kiosk:button` and the count `kiosk:count`, clear of the admin corner |
| `modules/program/tests/` | the press-everything test, by mouse and by finger, and the screen's cases |

The guides are `docs/KIOSK.md` and `docs/TOUCH.md`.
