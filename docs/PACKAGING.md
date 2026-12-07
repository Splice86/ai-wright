# Packaging an ai-wright desktop program

The scripts assume a LÖVE program directory with `main.lua` at its root. If the program does not carry
its own `modules/core` directory, the packager copies the module into the staging tree. From the
staged copy it removes `modules/core/spec`, `modules/core/dev`, every module's `tests/` folder,
`spec/`, `docs/`, `tools/bridge`, `.git`, `.ai-wright/`, `.pi/`, `.agents/`, `.mcp.json`,
`AGENTS.md`, `START_HERE.md` and `PROGRAM_SPEC.md`.

A program with a tray icon carries `modules/tray`; its helper is run by the packaged program's own
LÖVE (a fused executable needs `love` on the `PATH` or `LOVE_BIN`, see [`TRAY.md`](TRAY.md)).

```sh
# Development without staging by hand
tools/run-program.sh programs/starter

# A plain .love file, useful for itch.io and quick tests
cd programs/starter          # after adding modules/core beside main.lua
zip -9 -r Starter.love .
love Starter.love
```

## Linux

```sh
tools/package-linux.sh programs/starter \
  --name Starter --out dist --version 1.0
# dist/Starter-linux.tar.gz
```

The tarball contains:

- `Starter.love`
- `run.sh` (uses `bin/love` if present, else `love` from `PATH`)
- `Starter` (a copy of `run.sh`; what the `.desktop` file runs)
- `Starter.desktop`
- optional `bin/love` when `--love-bin` is passed
- optional `Starter.png` when `--icon` is passed

LÖVE is normally a distro dependency (`apt install love`, `pacman -S love`, `flatpak install
love`). Bundling a `love` binary with `--love-bin` only works on machines with compatible
SDL/OpenGL libraries; do not treat it as a universal static build.

For a single-file Linux distribution, build an AppImage with `linuxdeploy` or `appimagetool`
around the same `.love` and a LÖVE runtime. The script intentionally stops at a tarball rather
than pretending one binary runs on every distro.

## Windows

Download the official LÖVE 11.5 win64 ZIP, then:

```sh
tools/package-windows.sh programs/starter \
  --name Starter --out dist \
  --love-zip ~/Downloads/love-11.5-win64.zip \
  --icon Starter.ico --version 1.0
# dist/Starter-windows.zip
```

The script copies the official runtime, concatenates `love.exe` and `Starter.love` into
`Starter.exe` (the classic LÖVE fusion), keeps the runtime DLLs, and zips the folder. The program
is inside the executable; no separate `.love` is needed.

- The `.ico` is copied but not embedded in the executable. Use `rcedit` or a resource editor
  in CI if Explorer must show it.
- Code signing with `signtool` is a release-pipeline step; unsigned binaries trigger SmartScreen.
- Build the Windows artifact on Windows or with a Windows runner. Cross-building the binary is
  not what this script does; it only assembles the official runtime.

## macOS

On a Mac with the official `love.app`:

```sh
tools/package-macos.sh programs/starter \
  --name Starter --out dist \
  --love-bundle /Applications/love.app \
  --icon Starter.icns --version 1.0
# dist/Starter-macos.zip
```

The script copies `love.app` to `Starter.app`, places `game.love` in
`Contents/Resources`, and uses `plutil` to set `CFBundleName`, `CFBundleDisplayName`,
`CFBundleIdentifier` and the version. `CFBundleIdentifier` becomes `com.example.<name>`; edit
the script or the plist for a real reverse-DNS id.

Before distribution:

```sh
codesign --deep --force --options runtime --sign "Developer ID Application: You" Starter.app
xcrun notarytool submit Starter-macos.zip --keychain-profile "notary" --wait
```

Gatekeeper rejects unsigned, unnotarized programs. The script leaves signing to the release
pipeline because certificates do not belong in a repository.

## Icons and metadata

- Linux: PNG, 256x256 or 512x512; copied as `Name.png` and referenced by the `.desktop` file.
- Windows: `.ico` with 16/32/48/256 frames; copy only unless you run `rcedit`.
- macOS: `.icns`; copied to `Contents/Resources` and referenced from `Info.plist`.
- `--version` lands in the README and the macOS plist.
- `conf.lua` owns window size, identity and disabled modules. Set `t.identity` to a stable name
  so saves do not collide with another program.
- Crashes on players' machines are kept in the save directory under `crash-reports/` (newest 10;
  `modules/core/crash.lua`). The program decides whether to show or send them on the next start:
  `crash.reports()`, `crash.read(id)`, `crash.clear(id)`.

## Release checklist

1. Run the specs (`love . --test` in a program, `love . --spec` in the toolkit) and the drive plans on the release commit.
2. Capture page screenshots and inspect one dark and one light frame.
3. Bump `--version` and the macOS `CFBundleShortVersionString`.
4. Build each platform on its own OS runner (or use the official runtime archives).
5. Sign Windows and macOS artifacts; keep hashes with the release.
6. Test the packaged artifact on a clean machine, not the development box.
7. If the program checks for updates, publish the new release manifest (`WEB.md`, "Update check").
