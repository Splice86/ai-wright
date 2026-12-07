# notepad

**The goto example.** The smallest complete ai-wright application: one editor, real files, a save
dialog, an unsaved-changes guard, a status bar, a menubar, a toolbar, line numbers, syntax
highlighting and an automation plan. About 500 lines of program code, and every layer a larger program
uses.

## Run it

```sh
love programs/notepad
tools/run-program.sh programs/notepad
tools/run-program.sh programs/notepad --file /tmp/note.lua
(love programs/notepad)          # in place: finds modules.core through the working directory
```

`--file` opens a document on start-up; the language comes from its extension (`.txt` is plain
text, with line numbers).

`run-program.sh` stages `modules/core` with the program in a temp directory, so nothing is copied into
the program permanently.

## Drive it

```sh
tools/run-program.sh programs/notepad --drive programs/notepad/plan.json
(love programs/notepad --drive programs/notepad/plan.json --log-file /tmp/np.log --shots /tmp/np-shots)
```

The plan's report and screenshot paths are literal (`/tmp/...`): on Windows create `C:\tmp` or edit them.
The run ends by itself (a default deadline; an error exits 70 with its message) and `--log-file` records
what it did. `--shots DIR` photographs every step that triggers something. All of it is in `../../docs/AUTOMATION.md`.

The plan focuses the editor, types, checks the dirty state, saves to `/tmp/notepad-example.txt`
through the in-window save dialog, types more, undoes, redoes, saves again, opens and cancels the
open dialog, toggles the theme, and captures a screenshot. It exits 0 only when every step passed
and writes a JSON report to `/tmp/ai-wright-notepad-report.json`.

This is the half that makes the example AI-first: an agent that cannot host Lua writes a plan and
reads the report, instead of looking at pixels.

## What it demonstrates

| layer | how |
|---|---|
| the shell | `modules.core.desktop`: menubar, toolbar, status bar, theme, About, dialogs |
| the editor | `modules.core.field` with `multiline` and `wrap` — carets, selection, undo/redo, codepoints |
| line numbers | `field` `gutter`: source lines, one number per wrapped paragraph, shifted click mapping |
| syntax | `modules.core.syntax` by extension: Lua, C, TOML, JSON, shell, Markdown; **`.txt` plain** |
| real files | `io.open` for read/write; `filedialog` for save/open, with the backend listing folders |
| dirty state | `program.text` vs `program.saved`; the title carries `*`, the status says `modified` |
| the guard | discarding changes is a dialog, not a silent `quit` |
| automation | an id on every control and a `plan.json` that asserts values, not pixels |
| only on change | `modules.core.loop`: a clean frame is a pump and a sleep; input, the caret, a toast or a save wakes the draw |

## Keys

`Ctrl+N` new · `Ctrl+O` open · `Ctrl+S` save · `Ctrl+Shift+S` save as · `Ctrl+Z` undo ·
`Ctrl+Shift+Z` redo · `Ctrl+X/C/V` clipboard · `Ctrl+A` select all · `Ctrl+B` sidebar (none here) ·
`F1` about · `Ctrl+Q` quit. **View** toggles line numbers, syntax highlighting and word wrap; the
status bar names the detected language.

## The deliberate simplifications

One buffer, no tabs. No find/replace. Files are read wholesale and written with `\n` line endings.
Highlighting is line-local, so a block comment that spans lines is not tracked across them; `.txt`
and unknown extensions are deliberately plain. The save dialog starts in `$TMPDIR` or `/tmp` so the
example cannot write into the repository by accident; change `DEFAULT_DIR` for a real program.

## Package it

```sh
tools/package-linux.sh programs/notepad --name Notepad --out dist
tools/package-windows.sh programs/notepad --name Notepad --out dist \
  --love-zip ~/Downloads/love-11.5-win64.zip
tools/package-macos.sh programs/notepad --name Notepad --out dist \
  --love-bundle /Applications/love.app
```

See [`../../docs/PACKAGING.md`](../../docs/PACKAGING.md) for icons, signing and the release checklist.
