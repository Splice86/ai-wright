# ai-wright dev console

The program scaffold, and a runnable proof of the development platform:

```sh
tools/run-program.sh programs/dev_console     # the program, in its window
pi                                    # the agent, in a terminal beside it
```

- Press `` ` `` to pause and open the dev panel: a log, STEP, RELOAD, TEST.
- PIN captures the moment you are looking at, with a note; the agent reads it with
  `program_pin`.
- `run-program.sh` runs a staged copy of this folder and the whole `modules/` tree, so here an edit reaches the
  next run and TEST runs every module's suites. The next two points are what a project made with
  `tools/new-project.sh` does under `love .`.
- Edit `modules/program/ui.lua` or `rules.lua` and the program reloads it without restarting.
- TEST runs the suites in `modules/program/tests/` on worker threads.
- `program_state` returns the small program state; `program_screenshot` returns the frame, without
  the panel.

The program module is `modules/program`; the toolkit is `modules/core`. Mechanics are pure Lua,
content is data files, the UI is reloadable, and the suites run off the main thread.
