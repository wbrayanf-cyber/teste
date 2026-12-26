// Local patch destinations are confined to the app's Documents/PatchTargets.
// This helper never uses WQAccess, external container grants or system paths.
#ifndef WQ_PATCH_TARGET_H
#define WQ_PATCH_TARGET_H
#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

#define WQ_PATCH_MAX_BYTES (64u * 1024u * 1024u)
#define WQ_PATCH_NAME_SIZE 256

bool WQPatchRelativePath(const char *path);
// Returns a directory descriptor and the final filename. Caller closes fd.
int WQPatchOpenParent(const char *home, const char *path, bool create,
                      char name[WQ_PATCH_NAME_SIZE]);
// Returns 0 (read), 1 (missing), -1 (error). Caller frees *data on success.
int WQPatchRead(int parent, const char *name, void **data, size_t *size, mode_t *mode);
// If expectedMissing is false, current bytes must match expected exactly.
// Replacement is atomic; remove is only allowed for a matching existing file.
int WQPatchCommit(int parent, const char *name, bool expectedMissing,
                  const void *expected, size_t expectedSize, bool remove,
                  const void *replacement, size_t replacementSize, mode_t mode);
#endif
