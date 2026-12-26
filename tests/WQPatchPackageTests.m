#include "WQPatchPackage.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

static void set32(uint8_t *p, uint32_t n)
{
    p[0] = (uint8_t)(n >> 24); p[1] = (uint8_t)(n >> 16);
    p[2] = (uint8_t)(n >> 8); p[3] = (uint8_t)n;
}

static void recheck(uint8_t *p, size_t length)
{
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, p, 20);
    crc = crc32(crc, p + WQ_PATCH_PACKAGE_HEADER_SIZE, (uInt)(length - WQ_PATCH_PACKAGE_HEADER_SIZE));
    set32(p + 20, (uint32_t)crc);
}

int main(void)
{
    const uint8_t payload[] = {0, 42, 255, 17, 0};
    uint8_t *encoded = NULL;
    size_t length = 0;
    WQPatchPackageView view;
    assert(!WQPatchPackageEncode("source.bin", "/outside", payload, sizeof(payload), &encoded, &length));
    assert(!WQPatchPackageEncode("source.bin", "../outside", payload, sizeof(payload), &encoded, &length));
    assert(!WQPatchPackageEncode("../source.bin", "dir/file", payload, sizeof(payload), &encoded, &length));
    assert(!WQPatchPackageEncode("source.bin", "a/file", payload, WQ_PATCH_MAX_BYTES + 1u, &encoded, &length));
    assert(!WQPatchPackageEncode("source.bin", "a/file", NULL, 1, &encoded, &length));
    assert(WQPatchPackageEncode("source.bin", "data/config.bin", payload, sizeof(payload), &encoded, &length));
    assert(WQPatchPackageDecode(encoded, length, &view));
    assert(!strcmp(view.name, "source.bin"));
    assert(!strcmp(view.destination, "data/config.bin"));
    assert(view.payloadSize == sizeof(payload) && !memcmp(view.payload, payload, sizeof(payload)));
    for (size_t n = 0; n < length; n++) assert(!WQPatchPackageDecode(encoded, n, &view));
    // A trailing byte, bad magic, header overflow and data corruption all fail.
    uint8_t *tampered = malloc(length + 1);
    assert(tampered);
    memcpy(tampered, encoded, length);
    tampered[length] = 0;
    assert(!WQPatchPackageDecode(tampered, length + 1, &view));
    tampered[0] = 0;
    assert(!WQPatchPackageDecode(tampered, length, &view));
    memcpy(tampered, encoded, length);
    set32(tampered + 12, UINT32_MAX);
    assert(!WQPatchPackageDecode(tampered, length, &view));
    memcpy(tampered, encoded, length);
    tampered[length - 1] ^= 0xff;
    assert(!WQPatchPackageDecode(tampered, length, &view));
    // A manually checksummed package still may not name an absolute target,
    // include traversal or smuggle a NUL into the path/name.
    const size_t pathOffset = WQ_PATCH_PACKAGE_HEADER_SIZE + strlen("source.bin");
    memcpy(tampered, encoded, length);
    tampered[pathOffset] = '/';
    recheck(tampered, length);
    assert(!WQPatchPackageDecode(tampered, length, &view));
    memcpy(tampered, encoded, length);
    memcpy(tampered + pathOffset, "../", 3);
    recheck(tampered, length);
    assert(!WQPatchPackageDecode(tampered, length, &view));
    memcpy(tampered, encoded, length);
    tampered[pathOffset + 1] = 0;
    recheck(tampered, length);
    assert(!WQPatchPackageDecode(tampered, length, &view));
    memcpy(tampered, encoded, length);
    tampered[WQ_PATCH_PACKAGE_HEADER_SIZE] = '/';
    recheck(tampered, length);
    assert(!WQPatchPackageDecode(tampered, length, &view));
    free(tampered);
    free(encoded);

    assert(WQPatchPackageEncode("empty.dat", "data/empty.dat", NULL, 0, &encoded, &length));
    assert(WQPatchPackageDecode(encoded, length, &view) && view.payloadSize == 0);
    free(encoded);

    // Maximum supported binary payload round-trips exactly.
    uint8_t *large = calloc(1, WQ_PATCH_MAX_BYTES);
    assert(large);
    large[WQ_PATCH_MAX_BYTES - 1] = 123;
    assert(WQPatchPackageEncode("large.dat", "data/large.dat", large, WQ_PATCH_MAX_BYTES, &encoded, &length));
    assert(WQPatchPackageDecode(encoded, length, &view));
    assert(view.payloadSize == WQ_PATCH_MAX_BYTES && view.payload[WQ_PATCH_MAX_BYTES - 1] == 123);
    free(encoded); free(large);
    puts("WQPatchPackageTests: passed");
    return 0;
}
