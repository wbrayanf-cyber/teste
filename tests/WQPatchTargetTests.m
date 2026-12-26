#define _POSIX_C_SOURCE 200809L
#include "WQPatchTarget.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void checkRead(int parent, const char *name, const char *expected)
{
    void *data; size_t size; mode_t mode;
    assert(WQPatchRead(parent, name, &data, &size, &mode) == 0);
    assert(size == strlen(expected) && !memcmp(data, expected, size));
    free(data);
}

int main(void)
{
    char home[1024]; const char *temp = getenv("TMPDIR");
    assert(snprintf(home, sizeof(home), "%s/wq-patch.XXXXXX", temp ? temp : "/tmp") < (int)sizeof(home));
    assert(mkdtemp(home));
    assert(!WQPatchRelativePath("/etc/file"));
    assert(!WQPatchRelativePath("../file"));
    assert(!WQPatchRelativePath("a/../file"));
    assert(!WQPatchRelativePath("a//file"));
    assert(!WQPatchRelativePath("a/file/"));
    assert(!WQPatchRelativePath("a/./file"));
    assert(!WQPatchRelativePath("a\\file"));
    assert(!WQPatchRelativePath(".wqpatch-1"));
    assert(WQPatchRelativePath("data/config.bin"));
    char name[WQ_PATCH_NAME_SIZE];
    assert(WQPatchOpenParent(home, "../escape", true, name) < 0);
    int fd = WQPatchOpenParent(home, "data/config.bin", true, name);
    assert(fd >= 0 && !strcmp(name, "config.bin"));
    void *buf; size_t len; mode_t mode;
    assert(WQPatchRead(fd, name, &buf, &len, &mode) == 1);
    assert(WQPatchCommit(fd, name, true, NULL, 0, false, "original", 8, 0640) == 0);
    checkRead(fd, name, "original");
    assert(WQPatchCommit(fd, name, false, "original", 8, false, "patch", 5, 0640) == 0);
    checkRead(fd, name, "patch");
    assert(WQPatchCommit(fd, name, false, "wrong", 5, false, "original", 8, 0640) < 0);
    checkRead(fd, name, "patch");
    assert(WQPatchCommit(fd, name, false, "patch", 5, false, "original", 8, 0640) == 0);
    checkRead(fd, name, "original");
    assert(WQPatchRead(fd, name, &buf, &len, &mode) == 0 && mode == 0640);
    free(buf);
    assert(WQPatchCommit(fd, "new", true, NULL, 0, false, "", 0, 0600) == 0);
    checkRead(fd, "new", "");
    assert(WQPatchCommit(fd, "new", false, "", 0, true, NULL, 0, 0600) == 0);
    assert(WQPatchRead(fd, "new", &buf, &len, &mode) == 1);
    assert(symlinkat("config.bin", fd, "link") == 0);
    assert(WQPatchCommit(fd, "link", true, NULL, 0, false, "x", 1, 0600) < 0);
    assert(WQPatchRead(fd, "link", &buf, &len, &mode) < 0);
    assert(unlinkat(fd, "link", 0) == 0);
    assert(linkat(fd, name, fd, "hard", 0) == 0);
    assert(WQPatchRead(fd, name, &buf, &len, &mode) < 0);
    assert(unlinkat(fd, "hard", 0) == 0);
    assert(symlinkat("/tmp", fd, "outside") == 0);
    assert(WQPatchOpenParent(home, "data/outside/file", true, name) < 0);
    assert(unlinkat(fd, "outside", 0) == 0);
    assert(unlinkat(fd, "config.bin", 0) == 0);
    close(fd);
    int top = WQPatchOpenParent(home, "file", false, name);
    assert(top >= 0);
    assert(unlinkat(top, "data", AT_REMOVEDIR) == 0);
    close(top);
    char path[1200];
    snprintf(path, sizeof(path), "%s/Documents/PatchTargets", home);
    assert(rmdir(path) == 0);
    snprintf(path, sizeof(path), "%s/Documents", home);
    assert(rmdir(path) == 0);
    assert(rmdir(home) == 0);
    puts("WQPatchTargetTests: passed");
    return 0;
}
