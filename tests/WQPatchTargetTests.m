#define _POSIX_C_SOURCE 200809L
#include "WQPatchTarget.h"
#include "WQDurableIO.h"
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
    if (!temp || !*temp) temp = "/tmp";
    // The macOS preflight exports TMPDIR with a trailing slash. Construct
    // one separator, not "//", so this fixture uses canonical path syntax
    // without weakening the production Data Folder path validator.
    size_t tempLength = strlen(temp);
    while (tempLength && temp[tempLength - 1] == '/') tempLength--;
    assert(tempLength < sizeof(home));
    int written = snprintf(home, sizeof(home), "%.*s/wq-patch.XXXXXX", (int)tempLength, temp);
    assert(written > 0 && written < (int)sizeof(home));
    assert(mkdtemp(home));
    assert(WQDurableWriteAll(-1, "x", 1) < 0 && errno == EBADF);
    assert(WQDurableSync(-1, 0) < 0 && errno == EBADF);
    assert(!WQPatchRelativePath("/etc/file"));
    assert(!WQPatchRelativePath("../file"));
    assert(!WQPatchRelativePath("a/../file"));
    assert(!WQPatchRelativePath("a//file"));
    assert(!WQPatchRelativePath("a/file/"));
    assert(!WQPatchRelativePath("a/./file"));
    assert(!WQPatchRelativePath("a\\file"));
    assert(!WQPatchRelativePath(".wqpatch-1"));
    assert(WQPatchRelativePath("data/config.bin"));
    char resolved[WQ_PATCH_RESOLVED_PATH_SIZE];
    // Same data folder as Apps: exact or descendant grant, never another
    // application's root or a sibling with a similar-looking name.
    const char *appRoot = "/data/app-A";
    assert(WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", appRoot, resolved));
    assert(!strcmp(resolved, "Documents/config.bin"));
    assert(WQPatchRelativeUnderRoot(appRoot, "Documents/cache/config.bin", "/data/app-A/Documents", resolved));
    assert(!strcmp(resolved, "cache/config.bin"));
    assert(WQPatchRelativeUnderRoot(appRoot, "Documents/cache/config.bin", "/data/app-A/Documents/cache", resolved));
    assert(!strcmp(resolved, "config.bin"));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-AB", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-B/Documents", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-A/Documents2", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-A/Documents/config.bin", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/../config.bin", appRoot, resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "/Documents/config.bin", appRoot, resolved));
    assert(!WQPatchRelativeUnderRoot("/data/../app-A", "config.bin", appRoot, resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-A/./Documents", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-A/Documents/../Documents", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/data/app-A/Documents/", resolved));
    assert(!WQPatchRelativeUnderRoot(appRoot, "Documents/config.bin", "/", resolved));

    assert(WQPatchResolvePath("data/config.bin", false, resolved));
    assert(!strcmp(resolved, "Documents/PatchTargets/data/config.bin"));
    assert(WQPatchResolvePath("Documents/data/config.bin", false, resolved));
    assert(!strcmp(resolved, "Documents/data/config.bin"));
    assert(WQPatchResolvePath("Documents/data/config.bin", true, resolved));
    assert(!strcmp(resolved, "Documents/PatchTargets/Documents/data/config.bin"));
    assert(WQPatchResolvePath("documents/patchtargets/data/config.bin", false, resolved));
    assert(!strcmp(resolved, "Documents/PatchTargets/data/config.bin"));
    assert(!WQPatchResolvePath("Documents/../Library/file", false, resolved));
    assert(!WQPatchResolvePath("Documents/Backups/file", false, resolved));
    assert(!WQPatchResolvePath("Documents/appbackups/file", false, resolved));
    assert(!WQPatchResolvePath("Documents/Inspectors/file", false, resolved));
    assert(!WQPatchResolvePath("Documents/.private.plist", false, resolved));
    assert(!WQPatchResolvePath("Documents", false, resolved));
    assert(!WQPatchResolvePath("Documents/PatchTargets", false, resolved));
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
    // A new explicit Documents path is written there, not inside PatchTargets.
    assert(WQPatchResolvePath("Documents/userdata/config.bin", false, resolved));
    int direct = WQPatchOpenResolvedParent(home, resolved, true, name);
    assert(direct >= 0 && !strcmp(name, "config.bin"));
    assert(WQPatchCommit(direct, name, true, NULL, 0, false, "original", 8, 0640) == 0);
    assert(WQPatchCommit(direct, name, false, "original", 8, false, "patch", 5, 0640) == 0);
    checkRead(direct, name, "patch");
    assert(WQPatchCommit(direct, name, false, "patch", 5, false, "original", 8, 0640) == 0);
    checkRead(direct, name, "original");
    assert(unlinkat(direct, name, 0) == 0);
    assert(symlinkat("/tmp", direct, "outside") == 0);
    assert(WQPatchOpenResolvedParent(home, "Documents/userdata/outside/file", true, name) < 0);
    assert(unlinkat(direct, "outside", 0) == 0);
    close(direct);
    assert(WQPatchOpenResolvedParent(home, "Library/file", true, name) < 0);
    assert(WQPatchOpenResolvedParent(home, "Documents/Inspectors/file", true, name) < 0);
    // New records use the chosen root, never Documents/PatchTargets.
    char external[1200];
    assert(snprintf(external, sizeof(external), "%s/authorized", home) < (int)sizeof(external));
    assert(mkdir(external, 0700) == 0);
    int authorized = open(external, O_RDONLY | O_DIRECTORY);
    assert(authorized >= 0);
    assert(mkdirat(authorized, "existing", 0700) == 0);
    assert(WQPatchOpenAuthorizedParent(authorized, "missing/file", name) < 0 && errno == ENOENT);
    assert(WQPatchOpenAuthorizedParent(authorized, "../escape", name) < 0);
    assert(WQPatchRelativeUnderRoot(external, "existing/config.bin", external, resolved));
    int parent = WQPatchOpenAuthorizedParent(authorized, resolved, name);
    assert(parent >= 0 && !strcmp(name, "config.bin"));
    assert(WQPatchCheckWritable(parent, name, true) == 0);
    assert(WQPatchCommit(parent, name, true, NULL, 0, false, "before", 6, 0640) == 0);
    assert(WQPatchCheckWritable(parent, name, false) == 0);
    assert(WQPatchCommit(parent, name, false, "before", 6, false, "new", 3, 0640) == 0);
    checkRead(parent, name, "new");
    // A grant to this exact subfolder resolves to the same file as the
    // full Data Folder root, not a copied filename in a separate folder.
    char grant[1300];
    assert(snprintf(grant, sizeof(grant), "%s/existing", external) < (int)sizeof(grant));
    assert(WQPatchRelativeUnderRoot(external, "existing/config.bin", grant, resolved));
    int descendant = open(grant, O_RDONLY | O_DIRECTORY);
    assert(descendant >= 0);
    int mapped = WQPatchOpenAuthorizedParent(descendant, resolved, name);
    assert(mapped >= 0); checkRead(mapped, name, "new");
    close(mapped); close(descendant);
    assert(WQPatchCommit(parent, name, false, "new", 3, false, "before", 6, 0640) == 0);
    checkRead(parent, name, "before");
    assert(fchmodat(parent, name, 0400, 0) == 0);
    if (geteuid() != 0) {
        assert(WQPatchCheckWritable(parent, name, false) < 0);
        assert(WQPatchCommit(parent, name, false, "before", 6, false, "bad", 3, 0640) < 0);
        checkRead(parent, name, "before");
    }
    assert(fchmodat(parent, name, 0640, 0) == 0);
    assert(fchmod(parent, 0500) == 0);
    if (geteuid() != 0) assert(WQPatchCheckWritable(parent, name, false) < 0);
    assert(fchmod(parent, 0700) == 0);
    assert(symlinkat("..", parent, "escape") == 0);
    assert(WQPatchOpenAuthorizedParent(authorized, "existing/escape/file", name) < 0);
    assert(unlinkat(parent, "escape", 0) == 0);
    assert(unlinkat(parent, "config.bin", 0) == 0);
    int newParent = WQPatchOpenAuthorizedParent(authorized, "existing/new.bin", name);
    assert(newParent >= 0 && WQPatchCommit(newParent, name, true, NULL, 0, false, "new", 3, 0600) == 0);
    assert(WQPatchCommit(newParent, name, false, "new", 3, true, NULL, 0, 0600) == 0);
    close(newParent);
    close(parent);
    assert(unlinkat(authorized, "existing", AT_REMOVEDIR) == 0);
    close(authorized);
    assert(rmdir(external) == 0);
    char path[1200];
    snprintf(path, sizeof(path), "%s/Documents/userdata", home);
    assert(rmdir(path) == 0);
    snprintf(path, sizeof(path), "%s/Documents/PatchTargets", home);
    assert(rmdir(path) == 0);
    snprintf(path, sizeof(path), "%s/Documents", home);
    assert(rmdir(path) == 0);
    assert(rmdir(home) == 0);
    puts("WQPatchTargetTests: passed");
    return 0;
}
