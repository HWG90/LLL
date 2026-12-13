# DiverKit Alpha 8.14.31 → Steam build 27243501, Update 8.0.1 (LuaJIT, r16)

The source here is the package that runs on 8.0.1, byte for byte: `DiverKit-8.14.31-LuaJIT-27243501-r16`, Addon
`d3a74c51…`, the same file as in Super LiberTEA LE 1.1.2. The diff is against the 8.14.31 release (Addon `9bf01912…`).
Source: HWG90/linux-hd2 `indev/diverkit-27243501` at 5dd03624.

## No build lock

The PE stamps (`0x6b18354f` exe, `0x6b1875f4` game.dll) only label the log. They gate nothing. DiverKit proves its 130
code windows and 10 thumbnail windows by their bytes when it starts.

## The 8.0.1 port (from r15)

- `apply_27243501.py` moved the windows by the game's shift runs. 97 of 130 code windows moved. 66 agree with the 8.0.1
  capture, and 61 were cold (not in the capture), so their call and RIP displacements were re-aimed at each target's
  own move. One was read in game: `live-windows-27243501.json`. That prediction was off only in the last 2 bytes, the
  next function's prologue.
- A cold window the game later warms with different bytes is relocated in place, but only when the masked bytes are
  the only difference.
- Weapon and stratagem setters are only read. An Apply waits until the game has run them.

## Fixes in r16

- **Apply on 8.0.1.** A progression block of up to 4096 rows went over `api.read`'s 256 KiB limit, so every Apply was
  rejected with "Progression catalog unavailable". The 184-byte states are now read in 128 KiB pieces, and Apply steps
  read the table in blocks instead of 4 bytes per row.
- **Masked window checks.** The current-window check compares masked, as the scan does. One exact miss had sent every
  window to the scan, which refused `extra_booster_offer_lookup`. `armory_preview_refresh` masks the 8 padding bytes
  between functions that 8.0.1 changed.
- **Stutter.** Startup (signature check, preset load, overrides) is spread over frames, and the frame that finishes it
  does nothing else. An Apply starts over three polled frames and never shares a frame with a panel redraw. Text widths
  are cached. The panel backing is its own retained GUI. The icon job's checks stay inside its frame share. Opening the
  Armory prepares the view signature at 1.5 ms a frame. XInput is called for empty slots only while a pad is connected:
  one call cost 7-20 ms under Wine. In the Armory the slowest frame is now 3.5 ms.
- **Slow-frame log.** A tick over 8 ms logs `perf.slow_tick` with the sections that shared it, down to each Win32 call
  of the pointer (`ptr_*`).

## Tests

Stock LuaJIT, from this folder's source, over the 8.0.1 captures (not included):

| Suite | Checks |
|---|---|
| `runtime.lua` (needs a live context file, not included) | 18 |
| `cold_pages.lua <game.dll>` | 10 |
| `loadout_screen.lua <game.dll>` | 3 |
| `capture_resolve.lua <game.dll> <exe>` | 8 |
| `transmog_compose.lua <Transmog armory.lua>` | 6 |
| `review_regressions.lua` | 27 |
| `readiness.lua <Transmog armory.lua>` | 10 |
| `weapon_initialization.lua` | 30 |
| `stratagem_initialization.lua <game.dll>` | 21 |

All 9 pass. (`tests/run.py` is the 26251122 runner and has that build's paths.)

## In game

8.0.1, Linux/Proton, LLL R38 for 27243501: DiverKit resolves with no failure, and a stratagem Apply was verified in the
harness (final pass 7). The full run passed in final pass 8. A first Apply of cosmetics and weapons in a fresh session
has not been driven by the harness yet.
