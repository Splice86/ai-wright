# ai-wright starter

A small desktop application that exercises the shell: menubar, toolbar, sidebar, three pages,
fields, a select, a spinner, lists, dialogs, toasts, theme switching and keyboard shortcuts.

## Run

From the repository root:

```sh
tools/run-program.sh programs/starter
(love programs/starter)          # in place: finds modules.core through the working directory
```

The script stages the program and the library in a temporary directory, so the program does not need a
copy of `modules/core` checked in. `--shot out.png` captures a frame and exits.

## Drive it

```sh
tools/run-program.sh programs/starter --drive programs/starter/plan.json
```

`plan.json` is the program's own automation plan: it clicks the sidebar, types a name into `details:name`,
presses a toolbar button, switches page, and asserts the content really changed. It exits 0 when
every step passed, 1 when one failed, 2 when the plan could not be read or run, 70 when the program crashed and
71 when it hit its deadline (`--timeout`, 120 s by default for a plan). It writes a JSON report (the path is in
the plan, and is literal: on Windows create `C:\tmp` or edit it) plus a screenshot, and `--log-file` records
what it did. An agent with no Lua host can write one of these instead of looking at pixels. A plan can also
**launch and drive another window** (for instance `programs/notepad`): see `../../docs/AUTOMATION.md` and
`../../docs/MULTIWINDOW.md`.

## Package

```sh
tools/package-linux.sh programs/starter --name Starter --out dist
tools/package-windows.sh programs/starter --name Starter --out dist \
  --love-zip ~/Downloads/love-11.5-win64.zip
tools/package-macos.sh programs/starter --name Starter --out dist \
  --love-bundle /Applications/love.app
```

See [`../../docs/PACKAGING.md`](../../docs/PACKAGING.md) for signing, icons, AppImage notes and the release checklist.
