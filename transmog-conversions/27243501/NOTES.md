# HD2 Transmog Foundation 0.2.4 → Steam build 27243501, Update 8.0.1 (LuaJIT, self-heal)

The sources here are the package that runs on 8.0.1, byte for byte. Super LiberTEA LE 1.1.2 ships the same package
(`HD2-Transmog-Foundation-LuaJIT-26926980-heal.1`; Addon `5d042eee…`, ArmoryInterface `347dcada…`). The diffs are
against the 0.2.4 release (Addon `3e54bb6f…`, ArmoryInterface `1a5ce3eb…`), as for 26251122. Source: HWG90/linux-hd2
`indev/transmog-selfheal` at bcec511a.

There is no 27243501 port map. The package keeps the 8.0.0 (26926980) addresses, and its game contract finds what moved
when it starts, so the same package runs on 8.0.0 and 8.0.1.

## What is new since 26251122

- **Ported through 26568081 and 26926980 (8.0.0)** the 26251122 way (a map and an asserted rewrite per build). Neither
  build got a folder here.
- **Self-heal (heal.1).** GameContract finds a moved function again with the update toolkit's ByteProof locator. It
  tries, in order: the old place, a proven neighbour's delta, then the only exact or masked match within 0x1000. On
  8.0.1 23 functions moved, and all 23 are found.
- **Late warm-up.** A function that was still cold (unreadable) during the search is found once the game has run it.
  Test `tests/late_warm.lua` over the 8.0.1 capture: 23 moved, 23 cold at the search, 23 found later, 23 adopted.
- Transmog needs only the LLL LuaJIT boot, not the Megapack loader (an earlier README line said otherwise).

## Tests

Stock LuaJIT. The capture images are not included.

| Test | Result (from this folder's sources) |
|---|---|
| `tests/late_warm.lua <foundation> <armory> <game.dll capture> <exe capture>` | 23 / 23 on 27243501 |
| `tests/presentation_unknown.lua <foundation> <armory>` | pass, 11 checks |
| `tests/process_mapped.lua <foundation>` | pass, 9 checks |
| `tests/cold_pages.lua` | 285 checks at build time (`receipt.json`), over the 26926980 images |
| `tests/heal_report.lua` | the locator's report format |

## In game

On 8.0.1 the package loads and its locator heals 17 symbols as proven and 7 as assumed. 31 stay cold until the Armory
is opened, and none is missing. Its rows passed the full harness run (final passes 7 and 8). The harness does not drive
the Armory terminal, so reading the catalogue, making a variant and applying it have not been checked in game on 8.0.1.
`receipt.json` (`archive_launch_accepted`, `full_feature_live_accepted`: false) says the same.
