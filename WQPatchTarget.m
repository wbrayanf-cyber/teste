#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#elif defined(__linux__)
#define _GNU_SOURCE
#endif
#define _POSIX_C_SOURCE 200809L
#include "WQPatchTarget.h"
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

bool WQPatchRelativePath(const char *path)
{
    if (!path || !*path || strlen(path) > 1024) return false;
    for (const char *part = path;;) {
        const char *end = strchr(part, '/');
        if (!validName(part, end ? (size_t)(end - part) : strlen(part))) return false;
        if (!end) return true;
        part = end + 1;
    }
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

int WQPatchOpenParent(const char *home, const char *path, bool create,
                      char name[WQ_PATCH_NAME_SIZE])
{
    if (!WQPatchRelativePath(path)) { errno = EINVAL; return -1; }
    int parent = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (parent < 0) return -1;
    int next = childDirectory(parent, "Documents", create);
    close(parent);
    if (next < 0) return -1;
    parent = childDirectory(next, "PatchTargets", create);
    close(next);
    if (parent < 0) return -1;
    for (const char *part = path;;) {
        const char *end = strchr(part, '/');
        size_t n = end ? (size_t)(end - part) : strlen(part);
        memcpy(name, part, n);
        name[n] = 0;
        if (!end) return parent;
        next = childDirectory(parent, name, create);
        close(parent);
        if (next < 0) return -1;
        parent = next;
        part = end + 1;
    }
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
    if (matches(parent, name, expectedMissing, expected, expectedSize) < 0) return -1;
    if (remove) {
        if (unlinkat(parent, name, 0) < 0) return -1;
        (void)fsync(parent);
        return 0;
    }
    char tmp[WQ_PATCH_NAME_SIZE];
    int fd = -1;
    for (unsigned i = 0; i < 1024; i++) {
        snprintf(tmp, sizeof(tmp), ".wqpatch-%ld-%u", (long)getpid(), i);
        fd = openat(parent, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0 || errno != EEXIST) break;
    }
    if (fd < 0) return -1;
    size_t done = 0;
    int err = 0;
    while (done < replacementSize) {
        ssize_t n = write(fd, (const unsigned char *)replacement + done, replacementSize - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { err = n < 0 ? errno : EIO; break; }
        done += (size_t)n;
    }
    if (!err && fchmod(fd, mode & 0777) < 0) err = errno;
    if (!err && fsync(fd) < 0) err = errno;
    if (close(fd) < 0 && !err) err = errno;
    if (!err && matches(parent, name, expectedMissing, expected, expectedSize) < 0) err = errno;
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
    return 0;
}
