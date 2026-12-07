# ai-wright dashboard starter

One line chart fed by a placeholder series, kept on disk by the recorder, so the chart opens with its past
already drawn.

<!-- toolkit only -->
`tools/new-program.sh --kind dashboard NAME` makes a project from it, with `modules/core`, `modules/charts`,
`modules/recorder`, `modules/web` and `modules/iot` beside it.
<!-- /toolkit only -->

```sh
love .                       # run it (in the toolkit repository: love programs/dashboard_starter)
love . --test                # every suite on worker threads, no window
love . --shot /abs/out.png   # one frame, then exit
love . --drive plan.json     # the critical path: the chart exists, readings arrive, a screenshot
```

| File | What |
|---|---|
| `main.lua` | the host adapter: the clock, the recorder (in the save directory, `history/`), the shell, the dev layer |
| `modules/program/feed.lua` | the placeholder data: a reading as a function of time. Replace it with a real source |
| `modules/program/ui.lua` | the one screen: `Charts.line` with the id `dashboard:chart` |
| `modules/program/tests/` | the press-everything test and the screen's cases |

A real source enters the same way the placeholder does: an MQTT topic (`docs/IOT.md`) or an HTTP poll
(`docs/WEB.md`), its reading pushed to the series and to the recorder. The guides are `docs/CHARTS.md` and
`docs/RECORDER.md`.
