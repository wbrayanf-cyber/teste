#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#elif defined(__linux__)
#define _GNU_SOURCE
#endif
#define _POSIX_C_SOURCE 200809L
#include "WQPatchTarget.h"
#include "WQDurableIO.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

static bool validName(const char *name, size_t n)
{
    if (!n || n >= WQ_PATCH_NAME_SIZE || (n == 1 && name[0] == '.') ||
        (n == 2 && !memcmp(name, "..", 2)) ||
        (n >= 9 && !strncasecmp(name, ".wqpatch-", 9))) return false;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)name[i];
        if (c < 32 || c == 127 || c == '\\' || c == '/') return false;
    }
    return true;
}

static bool validPath(const char *path, size_t limit)
{
    if (!path || !*path || strlen(path) > limit) return false;
    for (const char *part = path;;) {
        const char *end = strchr(part, '/');
        if (!validName(part, end ? (size_t)(end - part) : strlen(part))) return false;
        if (!end) return true;
        part = end + 1;
    }
}

bool WQPatchRelativePath(const char *path)
{
    return validPath(path, 1024);
}

bool WQPatchRelativeUnderRoot(const char *appRoot, const char *destination,
                              const char *authorizedRoot, char relative[WQ_PATCH_RESOLVED_PATH_SIZE])
{
    if (!relative) return false;
    relative[0] = 0;
    if (!appRoot || appRoot[0] != '/' || !validPath(appRoot + 1, 4096) ||
        !authorizedRoot || authorizedRoot[0] != '/' || !validPath(authorizedRoot + 1, 4096) ||
        !WQPatchRelativePath(destination)) return false;
    size_t rootLength = strlen(appRoot), grantLength = strlen(authorizedRoot);
    if (grantLength < rootLength || memcmp(authorizedRoot, appRoot, rootLength) ||
        (grantLength > rootLength && authorizedRoot[rootLength] != '/')) return false;
    const char *suffix = destination;
    if (grantLength > rootLength) {
        const char *grantSuffix = authorizedRoot + rootLength + 1;
        size_t n = strlen(grantSuffix);
        if (strlen(destination) <= n || memcmp(destination, grantSuffix, n) || destination[n] != '/') return false;
        suffix = destination + n + 1;
    }
    size_t n = strlen(suffix);
    if (!n || n >= WQ_PATCH_RESOLVED_PATH_SIZE) return false;
    memcpy(relative, suffix, n + 1);
    return true;
}

static bool componentIs(const char *part, size_t n, const char *value)
{
    return n == strlen(value) && !strncasecmp(part, value, n);
}

// Direct Documents paths cannot name app-owned backup/library/inspector or
// hidden management data. A conservative ASCII first component also avoids
// Unicode case-fold aliases of those reserved directory names. Paths inside
// the isolated PatchTargets directory retain their original name rules.
static bool allowedDocumentPath(const char *relative)
{
    if (!relative || !*relative) return false;
    const char *end = strchr(relative, '/');
    size_t n = end ? (size_t)(end - relative) : strlen(relative);
    if (componentIs(relative, n, "PatchTargets")) return end && end[1];
    if (!n || relative[0] == '.' || (n >= 2 && !strncasecmp(relative, "wq", 2))) return false;
    const char *reserved[] = {"Backups", "AppBackups", "Inspectors", "Inbox", "RecentlyDeleted"};
    for (size_t i = 0; i < sizeof(reserved) / sizeof(reserved[0]); i++)
        if (componentIs(relative, n, reserved[i])) return false;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)relative[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == ' ')) return false;
    }
    return true;
}

bool WQPatchResolvePath(const char *path, bool legacy, char resolved[WQ_PATCH_RESOLVED_PATH_SIZE])
{
    if (!resolved) return false;
    resolved[0] = 0;
    if (!WQPatchRelativePath(path)) return false;
    const char *relative = path;
    const char *prefix = "Documents/PatchTargets/";
    if (!legacy && !strncasecmp(path, "Documents/", 10)) {
        relative = path + 10;
        if (!allowedDocumentPath(relative)) return false;
        prefix = "Documents/";
        // Canonicalize the isolated root spelling on case-sensitive volumes.
        if (!strncasecmp(relative, "PatchTargets/", 13)) {
            prefix = "Documents/PatchTargets/";
            relative += 13;
        }
    } else if (!legacy && !strcasecmp(path, "Documents")) {
        return false; // the Documents directory is not a file target
    }
    int written = snprintf(resolved, WQ_PATCH_RESOLVED_PATH_SIZE, "%s%s", prefix, relative);
    return written > 0 && (size_t)written < WQ_PATCH_RESOLVED_PATH_SIZE;
}

static int childDirectory(int parent, const char *name, bool create)
{
    int fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0 && errno == ENOENT && create) {
        if (mkdirat(parent, name, 0700) < 0 && errno != EEXIST) return -1;
        fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    return fd;
}

int WQPatchOpenAuthorizedParent(int root, const char *path, char name[WQ_PATCH_NAME_SIZE])
{
    if (!WQPatchRelativePath(path)) { errno = EINVAL; return -1; }
    int parent = fcntl(root, F_DUPFD_CLOEXEC, 0);
    if (parent < 0) return -1;
    for (const char *part = path;;) {
        const char *end = strchr(part, '/');
        size_t n = end ? (size_t)(end - part) : strlen(part);
        memcpy(name, part, n);
        name[n] = 0;
        if (!end) return parent;
        int next = childDirectory(parent, name, false);
        int code = errno;
        close(parent);
        if (next < 0) { errno = code; return -1; }
        parent = next;
        part = end + 1;
    }
}

int WQPatchCheckWritable(int parent, const char *name, bool missing)
{
    if (!name || !validName(name, strlen(name))) { errno = EINVAL; return -1; }
    if (faccessat(parent, ".", W_OK | X_OK, 0) < 0) return -1;
    if (!missing && faccessat(parent, name, W_OK, 0) < 0) return -1;
    return 0;
}

int WQPatchOpenResolvedParent(const char *home, const char *resolved, bool create,
                              char name[WQ_PATCH_NAME_SIZE])
{
    if (!validPath(resolved, WQ_PATCH_RESOLVED_PATH_SIZE - 1) ||
        strncmp(resolved, "Documents/", 10) || !allowedDocumentPath(resolved + 10)) {
        errno = EINVAL; return -1;
    }
    // Only the trusted own-app home is opened. Every subsequent component is
    // traversed by descriptor without symlinks; no external grants are used.
    int parent = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (parent < 0) return -1;
    for (const char *part = resolved;;) {
        const char *end = strchr(part, '/');
        size_t n = end ? (size_t)(end - part) : strlen(part);
        memcpy(name, part, n);
        name[n] = 0;
        if (!end) return parent;
        int next = childDirectory(parent, name, create);
        int code = errno;
        close(parent);
        if (next < 0) { errno = code; return -1; }
        parent = next;
        part = end + 1;
    }
}

int WQPatchOpenParent(const char *home, const char *path, bool create,
                      char name[WQ_PATCH_NAME_SIZE])
{
    char resolved[WQ_PATCH_RESOLVED_PATH_SIZE];
    if (!WQPatchResolvePath(path, true, resolved)) { errno = EINVAL; return -1; }
    return WQPatchOpenResolvedParent(home, resolved, create, name);
}

int WQPatchRead(int parent, const char *name, void **data, size_t *size, mode_t *mode)
{
    *data = NULL; *size = 0; *mode = 0;
    if (!name || !validName(name, strlen(name))) { errno = EINVAL; return -1; }
    int fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return errno == ENOENT ? 1 : -1;
    struct stat st;
    if (fstat(fd, &st) < 0) { int e = errno; close(fd); errno = e; return -1; }
    if (!S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_size < 0 ||
        (unsigned long long)st.st_size > WQ_PATCH_MAX_BYTES) {
        close(fd); errno = EINVAL; return -1;
    }
    size_t length = (size_t)st.st_size;
    unsigned char *buffer = malloc(length ? length : 1);
    if (!buffer) { close(fd); errno = ENOMEM; return -1; }
    size_t done = 0;
    while (done < length) {
        ssize_t n = read(fd, buffer + done, length - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { int e = n < 0 ? errno : EIO; free(buffer); close(fd); errno = e; return -1; }
        done += (size_t)n;
    }
    unsigned char extra;
    ssize_t n;
    do { n = read(fd, &extra, 1); } while (n < 0 && errno == EINTR);
    struct stat after;
    bool stable = n == 0 && fstat(fd, &after) == 0 && after.st_size == st.st_size &&
        after.st_nlink == 1 && after.st_mtime == st.st_mtime && after.st_ctime == st.st_ctime;
    close(fd);
    if (!stable) { free(buffer); errno = EBUSY; return -1; }
    *data = buffer; *size = length; *mode = st.st_mode & 0777;
    return 0;
}

static int matches(int parent, const char *name, bool missing, const void *bytes, size_t length)
{
    void *current; size_t size; mode_t mode;
    int status = WQPatchRead(parent, name, &current, &size, &mode);
    if (status < 0) return -1;
    bool same = missing ? status == 1 :
        status == 0 && size == length && (size == 0 || !memcmp(current, bytes, size));
    free(current);
    if (!same) { errno = EBUSY; return -1; }
    return 0;
}

int WQPatchCommit(int parent, const char *name, bool expectedMissing,
                  const void *expected, size_t expectedSize, bool remove,
                  const void *replacement, size_t replacementSize, mode_t mode)
{
    if (expectedSize > WQ_PATCH_MAX_BYTES || replacementSize > WQ_PATCH_MAX_BYTES ||
        (expectedSize && !expected) || (replacementSize && !replacement) ||
        (remove && expectedMissing)) { errno = EINVAL; return -1; }
    if (matches(parent, name, expectedMissing, expected, expectedSize) < 0 ||
        WQPatchCheckWritable(parent, name, expectedMissing) < 0) return -1;
    if (remove) {
        if (unlinkat(parent, name, 0) < 0) return -1;
        (void)fsync(parent);
        return matches(parent, name, true, NULL, 0);
    }
    char tmp[WQ_PATCH_NAME_SIZE];
    int fd = -1;
    for (unsigned i = 0; i < 1024; i++) {
        snprintf(tmp, sizeof(tmp), ".wqpatch-%ld-%u", (long)getpid(), i);
        fd = openat(parent, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0 || errno != EEXIST) break;
    }
    if (fd < 0) return -1;
    int err = WQDurableWriteAll(fd, replacement, replacementSize) < 0 ? errno : 0;
    if (!err && fchmod(fd, mode & 0777) < 0) err = errno;
    if (!err && WQDurableSync(fd, 0) < 0) err = errno;
    if (close(fd) < 0 && !err) err = errno;
    if (!err && (matches(parent, name, expectedMissing, expected, expectedSize) < 0 ||
                 WQPatchCheckWritable(parent, name, expectedMissing) < 0)) err = errno;
    if (!err) {
        // A new file must not clobber a file that appeared after the check.
        if (expectedMissing) {
#if defined(__APPLE__)
            if (renameatx_np(parent, tmp, parent, name, RENAME_EXCL) < 0) err = errno;
#elif defined(__linux__)
            if (renameat2(parent, tmp, parent, name, RENAME_NOREPLACE) < 0) err = errno;
#else
            err = ENOTSUP;
#endif
        } else if (renameat(parent, tmp, parent, name) < 0) err = errno;
    }
    if (err) { (void)unlinkat(parent, tmp, 0); errno = err; return -1; }
    (void)fsync(parent);
    return matches(parent, name, false, replacement, replacementSize);
}
