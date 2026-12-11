/* Offline check of steam_stock.c under Wine: the stock startup hash of a game data folder (argument 1: the game root
 * as a Windows path), and LZ4 / bounds refusals on made-up input. Prints one line per check; exit 0 when all pass. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "steam_stock.c"
static int failures;
#define CHECK(c, m) do { if (c) printf("ok   %s\n", m); else { printf("FAIL %s\n", m); ++failures; } } while (0)
int wmain(int argc, wchar_t **argv) {
    char found[65]; const char *why = NULL;
    unsigned char out[16];
    /* literals only: 0x50 = 5 literals */
    static const unsigned char lit[] = {0x50, 'h', 'e', 'l', 'l', 'o'};
    /* 1 literal 'a', match offset 1 length 4+3=7 -> "aaaaaaaa", then empty last literals */
    static const unsigned char rep[] = {0x13, 'a', 0x01, 0x00, 0x00};
    static const unsigned char bad[] = {0x13, 'a', 0x02, 0x00, 0x00};
    CHECK(lll_stock_lz4(lit, sizeof(lit), out, 5) && !memcmp(out, "hello", 5), "lz4 literals");
    CHECK(lll_stock_lz4(rep, sizeof(rep), out, 8) && !memcmp(out, "aaaaaaaa", 8), "lz4 overlapping match");
    CHECK(!lll_stock_lz4(bad, sizeof(bad), out, 8), "lz4 offset before output refused");
    CHECK(!lll_stock_lz4(lit, sizeof(lit), out, 4), "lz4 overlong output refused");
    CHECK(!lll_stock_verified(L"C:\\no\\such\\game", found, &why) && why, "missing game refused");
    if (argc > 1) {
        int ok = lll_stock_verified(argv[1], found, &why);
        printf("stock startup %s (%s)\n", found[0] ? found : "-", why ? why : "verified");
        CHECK(ok, "stock startup script of the installed game");
    }
    printf("%s\n", failures ? "FAILED" : "PASSED");
    return failures != 0;
}
