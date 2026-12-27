// Descriptor-based file operations. Legacy records use the own Documents
// resolver; new records use an explicitly authorized directory URL.
#ifndef WQ_PATCH_TARGET_H
#define WQ_PATCH_TARGET_H
#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

#define WQ_PATCH_MAX_BYTES (64u * 1024u * 1024u)
#define WQ_PATCH_NAME_SIZE 256
#define WQ_PATCH_RESOLVED_PATH_SIZE 1050

bool WQPatchRelativePath(const char *path);
// A folder grant must be the selected data root or a descendant of it,
// and must contain the *exact* requested file. No normalization/redirect.
bool WQPatchRelativeUnderRoot(const char *appRoot, const char *destination,
                              const char *authorizedRoot, char relative[WQ_PATCH_RESOLVED_PATH_SIZE]);
// Resolves a user path to its exact location relative to the local app home.
// legacy=true retains the previous PatchTargets prefix for existing journals.
bool WQPatchResolvePath(const char *path, bool legacy, char resolved[WQ_PATCH_RESOLVED_PATH_SIZE]);
int WQPatchOpenResolvedParent(const char *home, const char *resolved, bool create,
                              char name[WQ_PATCH_NAME_SIZE]);
// Returns a directory descriptor and the final filename. Caller closes fd.
int WQPatchOpenParent(const char *home, const char *path, bool create,
                      char name[WQ_PATCH_NAME_SIZE]);
// Opens an existing relative parent under an already authorized directory.
// No directory creation, no symlinks, no path redirection.
int WQPatchOpenAuthorizedParent(int root, const char *path, char name[WQ_PATCH_NAME_SIZE]);
// Verify directory and (if present) regular file write permission before journaling.
int WQPatchCheckWritable(int parent, const char *name, bool missing);
// Returns 0 (read), 1 (missing), -1 (error). Caller frees *data on success.
int WQPatchRead(int parent, const char *name, void **data, size_t *size, mode_t *mode);
// If expectedMissing is false, current bytes must match expected exactly.
// Replacement is atomic; remove is only allowed for a matching existing file.
int WQPatchCommit(int parent, const char *name, bool expectedMissing,
                  const void *expected, size_t expectedSize, bool remove,
                  const void *replacement, size_t replacementSize, mode_t mode);
#endif
