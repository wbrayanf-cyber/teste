// Portable, single-file binary package for local WQ patches. No archive paths,
// executable metadata, container IDs, or absolute destinations are accepted.
#ifndef WQ_PATCH_PACKAGE_H
#define WQ_PATCH_PACKAGE_H
#include "WQPatchTarget.h"
#include <stdint.h>

#define WQ_PATCH_PACKAGE_HEADER_SIZE 24u
#define WQ_PATCH_PACKAGE_PATH_SIZE 1025u
#define WQ_PATCH_PACKAGE_MAX_BYTES (WQ_PATCH_PACKAGE_HEADER_SIZE + WQ_PATCH_NAME_SIZE - 1u + WQ_PATCH_PACKAGE_PATH_SIZE - 1u + WQ_PATCH_MAX_BYTES)

typedef struct {
    char name[WQ_PATCH_NAME_SIZE];
    char destination[WQ_PATCH_PACKAGE_PATH_SIZE];
    const uint8_t *payload; // borrows the input bytes; do not free separately
    size_t payloadSize;
} WQPatchPackageView;

// The result is heap allocated and must be freed by the caller.
bool WQPatchPackageEncode(const char *name, const char *destination, const void *payload,
                         size_t payloadSize, uint8_t **result, size_t *resultSize);
// The decoder checks framing, exact length, checksum, filenames and relative paths.
bool WQPatchPackageDecode(const void *input, size_t length, WQPatchPackageView *result);
#endif
