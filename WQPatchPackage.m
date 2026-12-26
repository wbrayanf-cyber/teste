#include "WQPatchPackage.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

static const uint8_t magic[8] = {'W','Q','P','A','T','C','H','1'};

static void put32(uint8_t *p, uint32_t n)
{
    p[0] = (uint8_t)(n >> 24); p[1] = (uint8_t)(n >> 16);
    p[2] = (uint8_t)(n >> 8); p[3] = (uint8_t)n;
}

static uint32_t get32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

static bool validFileName(const char *name)
{
    return name && strlen(name) < WQ_PATCH_NAME_SIZE && !strchr(name, '/') && WQPatchRelativePath(name);
}

// A checksum detects damaged transfers; it is not an authenticity signature.
static uint32_t checksum(const uint8_t *bytes, size_t length)
{
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, bytes, 20);
    crc = crc32(crc, bytes + WQ_PATCH_PACKAGE_HEADER_SIZE, (uInt)(length - WQ_PATCH_PACKAGE_HEADER_SIZE));
    return (uint32_t)crc;
}

bool WQPatchPackageEncode(const char *name, const char *destination, const void *payload,
                         size_t payloadSize, uint8_t **result, size_t *resultSize)
{
    if (!result || !resultSize) return false;
    *result = NULL; *resultSize = 0;
    if (!validFileName(name) || !WQPatchRelativePath(destination) ||
        payloadSize > WQ_PATCH_MAX_BYTES || (payloadSize && !payload)) return false;
    size_t nameSize = strlen(name), pathSize = strlen(destination);
    size_t total = WQ_PATCH_PACKAGE_HEADER_SIZE + nameSize + pathSize + payloadSize;
    uint8_t *bytes = malloc(total);
    if (!bytes) return false;
    memcpy(bytes, magic, sizeof(magic));
    put32(bytes + 8, (uint32_t)nameSize);
    put32(bytes + 12, (uint32_t)pathSize);
    put32(bytes + 16, (uint32_t)payloadSize);
    memcpy(bytes + WQ_PATCH_PACKAGE_HEADER_SIZE, name, nameSize);
    memcpy(bytes + WQ_PATCH_PACKAGE_HEADER_SIZE + nameSize, destination, pathSize);
    if (payloadSize) memcpy(bytes + WQ_PATCH_PACKAGE_HEADER_SIZE + nameSize + pathSize, payload, payloadSize);
    put32(bytes + 20, checksum(bytes, total));
    *result = bytes; *resultSize = total;
    return true;
}

bool WQPatchPackageDecode(const void *input, size_t length, WQPatchPackageView *result)
{
    if (!result) return false;
    memset(result, 0, sizeof(*result));
    if (!input || length < WQ_PATCH_PACKAGE_HEADER_SIZE || length > WQ_PATCH_PACKAGE_MAX_BYTES) return false;
    const uint8_t *bytes = input;
    if (memcmp(bytes, magic, sizeof(magic))) return false;
    size_t nameSize = get32(bytes + 8), pathSize = get32(bytes + 12), payloadSize = get32(bytes + 16);
    if (!nameSize || nameSize >= WQ_PATCH_NAME_SIZE || !pathSize || pathSize >= WQ_PATCH_PACKAGE_PATH_SIZE ||
        payloadSize > WQ_PATCH_MAX_BYTES ||
        length != WQ_PATCH_PACKAGE_HEADER_SIZE + nameSize + pathSize + payloadSize ||
        get32(bytes + 20) != checksum(bytes, length)) return false;
    const uint8_t *body = bytes + WQ_PATCH_PACKAGE_HEADER_SIZE;
    if (memchr(body, 0, nameSize + pathSize)) return false;
    WQPatchPackageView candidate = {0};
    memcpy(candidate.name, body, nameSize);
    memcpy(candidate.destination, body + nameSize, pathSize);
    if (!validFileName(candidate.name) || !WQPatchRelativePath(candidate.destination)) return false;
    candidate.payload = body + nameSize + pathSize;
    candidate.payloadSize = payloadSize;
    *result = candidate;
    return true;
}
