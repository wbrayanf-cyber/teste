#ifndef WQ_DURABLE_IO_H
#define WQ_DURABLE_IO_H
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <unistd.h>

// Shared by the Apps backup/restore journal and Patches' single-file
// transaction. These routines use only the already-open file descriptor;
// they never request permissions, resolve a container or obtain a new grant.
static inline int WQDurableWriteAll(int fd, const void *bytes, size_t length)
{
    const uint8_t *p = bytes;
    while (length) {
        ssize_t n = write(fd, p, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { if (n == 0) errno = EIO; return -1; }
        p += n;
        length -= (size_t)n;
    }
    return 0;
}

// Prefer F_FULLFSYNC where available. Only a filesystem which cannot perform
// it may fall back to fsync; a genuine storage error must not be hidden.
// testFullSyncErrno is zero in production and preserves the existing host test
// injection behavior of the Apps durable writer.
static inline int WQDurableSync(int fd, int testFullSyncErrno)
{
#ifdef F_FULLFSYNC
    int rc;
    do { rc = fcntl(fd, F_FULLFSYNC); } while (rc != 0 && errno == EINTR);
    int err = rc == 0 ? 0 : errno;
    if (rc == 0 && testFullSyncErrno) { rc = -1; err = testFullSyncErrno; }
    if (rc == 0) return 0;
    if (err != ENOTSUP && err != ENOTTY && err != EINVAL) { errno = err; return -1; }
#else
    (void)testFullSyncErrno;
#endif
    int rc2;
    do { rc2 = fsync(fd); } while (rc2 != 0 && errno == EINTR);
    return rc2;
}
#endif
