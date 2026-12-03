# Web and iPhone build (work in progress)

This fork adds a WebAssembly build of Bravely Emerald, with all of its HD-2D effects, as the base for an iPhone app.
**It contains no game data.** You build it yourself from a dump of your own Pokémon Emerald cartridge, and the
result is for your own use only: do not share builds, they contain Nintendo's game data.

## How it works

- The game needs 4-byte pointers, so it is compiled to 32-bit WebAssembly with Emscripten instead of a 64-bit iPhone
  binary. The game's assembly data (scripts, music) is assembled as 32-bit x86 and converted to WebAssembly by
  `elf2wasm.py`, which keeps every pointer as a relocation.
- The desktop OpenGL 2.1 renderer runs on WebGL through [gl4es](https://github.com/ptitSeb/gl4es).
- The game thread becomes a fiber (Asyncify), stepped once per frame from the main loop; frames are paced by
  `requestAnimationFrame`. The changes are under `#ifdef __EMSCRIPTEN__` in `src/platform/`.
- Saves and settings (`userdata/`) are kept in the browser's IndexedDB.

## Build (Linux or WSL)

```sh
tools/web/setup.sh                      # once: host tools, Emscripten and gl4es, in ~/bravely-ios (no root)
tools/fetch_assets.sh /path/to/emerald.gba
tools/web/build.sh                      # writes ~/bravely-ios/web: index.html, game.js, game.wasm, game.data
cd ~/bravely-ios/web && python3 -m http.server 8642
```

Then open http://localhost:8642/. Keys: Z = A, X = B, Enter = Start, \ = Select, arrows, A/S = L/R.

## Status

- Working in a desktop browser: title, new game, the 3D overworld with depth blur, the start menu, saves.
- Not done yet: touch controls, the iPhone app wrapper, and checking every effect, battles and weather.
- Planned: an app that asks for your ROM on first launch and builds its game data from it, so nothing of the game is
  shipped with the app.
