/* Byte proof of the one stock file LLL depends on: the startup script f476df93691895fa in the stock archive
 * 9ba626afa44a3aa3. LLL's boot patch replaces that script with a wrapper that carries a copy of it, so the wrapper is
 * right exactly while the game's own copy is the one it was built from. This reads the game's copy from the stock
 * bundles (data/bundles.nxa and data/bundles.NN.nxa, never a patch) and compares its SHA-256 with the copy's.
 * It replaces the old whole-file pins on helldivers2.exe and game.dll: a game update that leaves the startup script
 * alone no longer stops LLL. Format as tools/steam_resources.py reads it (DSAA index in a DSAR container, DSAR blocks
 * stored or LZ4). Read-only, bounded, no allocation beyond the index and one block.
 * Include in one translation unit after <windows.h>, <bcrypt.h>, <stdio.h>, <stdint.h>, <stdlib.h>, <string.h>. */

#ifndef LLL_STEAM_STOCK_C
#define LLL_STEAM_STOCK_C
#define LLL_STOCK_ARCHIVE "9ba626afa44a3aa3"
#define LLL_STOCK_RESOURCE UINT64_C(0xf476df93691895fa)
/* SHA-256 of the whole stock resource (8-byte frame included), as builds/<build>/stock/startup-f476df93691895fa.bin.
 * Unchanged on 26251122, 26568081, 26926980 and 27243501. */
static const char lll_stock_startup_sha[] = "e0c2f6b48225c07cc612d9f412c9b050abcf5c04093dd5f2b9b425d8878d0841";

typedef struct LLLStockDsar {
    FILE *file;
    uint64_t size;
    uint32_t count;
    unsigned char *table; /* count * 32 bytes: logical u64, physical u64, raw u32, packed u32, codec u8 */
} LLLStockDsar;

static uint32_t lll_stock_u32(const unsigned char *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t lll_stock_u64(const unsigned char *p) { return (uint64_t)lll_stock_u32(p) | (uint64_t)lll_stock_u32(p + 4) << 32; }

/* LZ4 block format; 1 when exactly `capacity` bytes were produced. */
static int lll_stock_lz4(const unsigned char *in, size_t size, unsigned char *out, size_t capacity) {
    size_t i = 0, o = 0;
    while (i < size) {
        unsigned token = in[i++];
        size_t literal = token >> 4, match, offset;
        if (literal == 15) { unsigned char b; do { if (i >= size) return 0; b = in[i++]; literal += b; } while (b == 255); }
        if (literal > size - i || literal > capacity - o) return 0;
        memcpy(out + o, in + i, literal); i += literal; o += literal;
        if (i == size) break;
        if (size - i < 2) return 0;
        offset = (size_t)in[i] | (size_t)in[i + 1] << 8; i += 2;
        if (!offset || offset > o) return 0;
        match = token & 15;
        if (match == 15) { unsigned char b; do { if (i >= size) return 0; b = in[i++]; match += b; } while (b == 255); }
        match += 4;
        if (match > capacity - o) return 0;
        for (size_t k = 0; k < match; ++k, ++o) out[o] = out[o - offset];
    }
    return o == capacity;
}

static void lll_stock_close(LLLStockDsar *d) {
    if (d->file) fclose(d->file);
    free(d->table);
    memset(d, 0, sizeof(*d));
}

static int lll_stock_open(LLLStockDsar *d, const wchar_t *path) {
    unsigned char header[32];
    uint64_t end, length, expected = 0;
    memset(d, 0, sizeof(*d));
    if (_wfopen_s(&d->file, path, L"rb") || !d->file) { d->file = NULL; return 0; }
    if (_fseeki64(d->file, 0, SEEK_END) || (length = (uint64_t)_ftelli64(d->file)) < 32 || _fseeki64(d->file, 0, SEEK_SET)) goto fail;
    if (fread(header, 1, 32, d->file) != 32) goto fail;
    if (lll_stock_u32(header) != 0x52415344u || lll_stock_u32(header + 4) != 0x10003u) goto fail;
    d->count = lll_stock_u32(header + 8);
    end = lll_stock_u32(header + 12);
    d->size = lll_stock_u64(header + 16);
    if (d->count > 1000000u || end < 32 + (uint64_t)d->count * 32 || end > length) goto fail;
    d->table = (unsigned char *)malloc((size_t)d->count * 32 + 1);
    if (!d->table || fread(d->table, 1, (size_t)d->count * 32, d->file) != (size_t)d->count * 32) goto fail;
    for (uint32_t index = 0; index < d->count; ++index) {
        const unsigned char *row = d->table + (size_t)index * 32;
        uint64_t logical = lll_stock_u64(row), physical = lll_stock_u64(row + 8);
        uint32_t raw = lll_stock_u32(row + 16), packed = lll_stock_u32(row + 20);
        unsigned codec = row[24];
        if (logical != expected || !raw || (codec == 3 && raw > 16u * 1024u * 1024u)) goto fail;
        if ((codec != 0 && codec != 3) || physical < end || physical + packed > length || !packed || (codec == 0 && raw != packed)) goto fail;
        expected += raw;
    }
    if (expected != d->size) goto fail;
    return 1;
fail:
    lll_stock_close(d);
    return 0;
}

/* Logical bytes [offset, offset+size) of a DSAR file. */
static int lll_stock_read(LLLStockDsar *d, uint64_t offset, size_t size, unsigned char *out) {
    size_t done = 0;
    if (offset > d->size || size > d->size - offset) return 0;
    for (uint32_t index = 0; index < d->count && done < size; ++index) {
        const unsigned char *row = d->table + (size_t)index * 32;
        uint64_t logical = lll_stock_u64(row), physical = lll_stock_u64(row + 8);
        uint32_t raw = lll_stock_u32(row + 16), packed = lll_stock_u32(row + 20);
        uint64_t low, high;
        if (logical + raw <= offset + done) continue;
        if (logical >= offset + size) break;
        low = offset + done - logical;
        high = offset + size - logical; if (high > raw) high = raw;
        if (row[24] == 0) {
            if (_fseeki64(d->file, (long long)(physical + low), SEEK_SET) || fread(out + done, 1, (size_t)(high - low), d->file) != (size_t)(high - low)) return 0;
        } else {
            unsigned char *in = (unsigned char *)malloc(packed), *block = (unsigned char *)malloc(raw);
            int ok = in && block && !_fseeki64(d->file, (long long)physical, SEEK_SET) && fread(in, 1, packed, d->file) == packed &&
                     lll_stock_lz4(in, packed, block, raw);
            if (ok) memcpy(out + done, block + low, (size_t)(high - low));
            free(in); free(block);
            if (!ok) return 0;
        }
        done += (size_t)(high - low);
    }
    return done == size;
}

typedef struct LLLStockIndex {
    const wchar_t *data;
    unsigned char *bytes;
    size_t size;
    uint32_t bundles;
    uint64_t length, chunk_at;
    uint32_t chunks;
    LLLStockDsar open[256];
} LLLStockIndex;

/* Bytes [offset, offset+size) of the stock archive the index found (its chunks may sit in several bundles). */
static int lll_stock_archive_read(LLLStockIndex *x, uint64_t offset, size_t size, unsigned char *out) {
    uint64_t previous = 0; int first = 1; size_t done = 0;
    if (offset > x->length || size > x->length - offset) return 0;
    for (uint32_t index = 0; index < x->chunks; ++index) {
        const unsigned char *row = x->bytes + x->chunk_at + (uint64_t)index * 16;
        uint64_t start = lll_stock_u64(row), packed = lll_stock_u64(row + 8);
        uint64_t end = index + 1 < x->chunks ? lll_stock_u64(row + 16) : x->length, low, high;
        uint32_t bundle = (uint32_t)(packed >> 56);
        uint64_t physical = packed & UINT64_C(0x00ffffffffffffff);
        if ((!first && start <= previous) || end <= start || end > x->length) return 0;
        first = 0; previous = start;
        if (end <= offset || start >= offset + size) continue;
        if (bundle >= x->bundles) return 0;
        if (!x->open[bundle].file) {
            wchar_t path[32768];
            if (swprintf_s(path, 32768, L"%s\\bundles.%02u.nxa", x->data, bundle) < 0 || !lll_stock_open(&x->open[bundle], path)) return 0;
        }
        low = start > offset ? start : offset;
        high = end < offset + size ? end : offset + size;
        if (low - offset != done || !lll_stock_read(&x->open[bundle], physical + low - start, (size_t)(high - low), out + done)) return 0;
        done += (size_t)(high - low);
    }
    return done == size;
}

static int lll_stock_sha256(const unsigned char *bytes, size_t size, char output[65]) {
    BCRYPT_ALG_HANDLE algorithm = NULL; BCRYPT_HASH_HANDLE hash = NULL;
    unsigned char value[32]; int ok = 0;
    if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, NULL, 0) < 0) goto done;
    if (BCryptCreateHash(algorithm, &hash, NULL, 0, NULL, 0, 0) < 0) goto done;
    if (BCryptHashData(hash, (PUCHAR)bytes, (ULONG)size, 0) < 0 || BCryptFinishHash(hash, value, sizeof(value), 0) < 0) goto done;
    for (int i = 0; i < 32; ++i) sprintf_s(output + i * 2, 3, "%02x", value[i]);
    ok = 1;
done:
    if (hash) BCryptDestroyHash(hash);
    if (algorithm) BCryptCloseAlgorithmProvider(algorithm, 0);
    return ok;
}

/* SHA-256 of the stock startup script under <data>. 1 and output filled, or 0 with *why set. */
static int lll_stock_startup_hash(const wchar_t *data, char output[65], const char **why) {
    LLLStockIndex x; LLLStockDsar index; wchar_t path[32768];
    unsigned char head[72], *table = NULL, *resource = NULL;
    uint32_t files, types, count; int ok = 0;
    memset(&x, 0, sizeof(x)); memset(&index, 0, sizeof(index)); x.data = data;
    *why = "stock index unreadable";
    if (swprintf_s(path, 32768, L"%s\\bundles.nxa", data) < 0 || !lll_stock_open(&index, path)) goto done;
    if (index.size < 24 || index.size > 128u * 1024u * 1024u) goto done;
    x.size = (size_t)index.size;
    if (!(x.bytes = (unsigned char *)malloc(x.size)) || !lll_stock_read(&index, 0, x.size, x.bytes)) goto done;
    *why = "stock index format unknown";
    if (lll_stock_u32(x.bytes) != 0x41415344u || lll_stock_u32(x.bytes + 4) != 0x10001u || lll_stock_u32(x.bytes + 8) != x.size) goto done;
    x.bundles = lll_stock_u32(x.bytes + 12); files = lll_stock_u32(x.bytes + 16);
    if (x.bundles > 256 || files > 1000000u || 24 + (uint64_t)files * 24 > x.size) goto done;
    *why = "stock archive " LLL_STOCK_ARCHIVE " not in the index";
    for (uint32_t i = 0; i < files; ++i) {
        const unsigned char *row = x.bytes + 24 + (size_t)i * 24;
        uint32_t name = lll_stock_u32(row + 8);
        if (name >= x.size || x.size - name < sizeof(LLL_STOCK_ARCHIVE) || memcmp(x.bytes + name, LLL_STOCK_ARCHIVE, sizeof(LLL_STOCK_ARCHIVE))) continue;
        x.length = lll_stock_u64(row); x.chunks = lll_stock_u32(row + 12); x.chunk_at = lll_stock_u64(row + 16);
        if (x.chunks > 1000000u || x.chunk_at > x.size || (uint64_t)x.chunks * 16 > x.size - x.chunk_at) goto done;
        break;
    }
    if (!x.chunks) goto done;
    *why = "stock archive unreadable";
    if (!lll_stock_archive_read(&x, 0, sizeof(head), head)) goto done;
    types = lll_stock_u32(head + 4); count = lll_stock_u32(head + 8);
    if (lll_stock_u32(head) != 0xf0000011u || types > 100000u || count > 100000u) goto done;
    if (!(table = (unsigned char *)malloc((size_t)count * 80 + 1)) ||
        !lll_stock_archive_read(&x, 72 + (uint64_t)types * 32, (size_t)count * 80, table)) goto done;
    *why = "stock startup script not in its archive";
    for (uint32_t i = 0; i < count; ++i) {
        const unsigned char *row = table + (size_t)i * 80;
        uint64_t offset = lll_stock_u64(row + 16); uint32_t size = lll_stock_u32(row + 56);
        if (lll_stock_u64(row) != LLL_STOCK_RESOURCE) continue;
        *why = "stock startup script unreadable";
        if (size > 64u * 1024u * 1024u || !(resource = (unsigned char *)malloc(size ? size : 1)) ||
            !lll_stock_archive_read(&x, offset, size, resource) || !lll_stock_sha256(resource, size, output)) goto done;
        ok = 1; *why = NULL;
        break;
    }
done:
    for (int i = 0; i < 256; ++i) if (x.open[i].file) lll_stock_close(&x.open[i]);
    lll_stock_close(&index);
    free(x.bytes); free(table); free(resource);
    return ok;
}

/* The gate: 1 when the stock startup script under <root>\data is the one the boot wrapper carries. */
static int lll_stock_verified(const wchar_t *root, char found[65], const char **why) {
    wchar_t data[32768];
    found[0] = 0;
    if (swprintf_s(data, 32768, L"%s\\data", root) < 0) { *why = "game path too long"; return 0; }
    if (!lll_stock_startup_hash(data, found, why)) return 0;
    if (strcmp(found, lll_stock_startup_sha)) { *why = "stock startup script changed"; return 0; }
    *why = NULL;
    return 1;
}
#endif
