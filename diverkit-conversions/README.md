# DiverKit conversions (LuaJIT)

DiverKit Alpha 8.14.31 ("Transmog Compatibility Fix", [Nexus Mods 16493](https://www.nexusmods.com/helldivers2/mods/16493),
file version 19), converted for the LuaJIT VM (`docs/LUAJIT-LIVE.md`). The original code is its author's. These are
ports of it, kept to its design. They change only what the game build and the LuaJIT VM need.

The port is plain LuaJIT, with real `ffi`/`bit`, no Lua 5.1 compatibility layer and no `cffi`. It needs only the LLL
LuaJIT boot. Its one option resource changes:

| Option folder | Resource | Name |
|---|---|---|
| `Addon` | `47f553e241c375a6` | `mods/codex/loadouts` |

Each build folder has:

- `<resource>.lua`: the installed source as plain Lua.
- `<resource>.diff`: against the 8.14.31 release's resource (`original_nexus.addon_sha256` in the receipt).
- `receipt.json`: the builder's validation receipt (hashes, the archive, the offline suites, the port map, the
  performance work, the live history). Local paths are shortened.
- `NOTES.md`: what changed and why, and what was checked in game.
- `tests/`: the offline suites, in stock LuaJIT over captured images of the build (not included).
- `live/`: read-only probes, run through Link's Link to Memory.

The option archive (`9ba626afa44a3aa3.patch_0`) holds the resource in the version-2 envelope (`<u32 length><u32 2>`
then the source), with empty `.stream` and `.gpu_resources` companions. The download is the `…-DiverKit.zip` of
[Super LiberTEA LE](https://github.com/HWG90/Super-LiberTEA-LE/releases). The builder and the evidence stay in the
porting workspace.

| Build | Status |
|---|---|
| 27243501 (Update 8.0.1) | r16, GUID `d5291c43-d348-5d7a-b671-4c064c361cde`, in Super LiberTEA LE 1.1.2. See `27243501/NOTES.md` |

Earlier builds (26088801 to 26926980) were ported the same way. They have no folder here.
