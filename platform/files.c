// POSIX operations that need descriptor flags, flock or fsync. The Blood
// caller owns validation, the edit and recovery decisions.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static bool path_from(const uint8_t *src, size_t len, char *path) {
    if (!len || len >= PATH_MAX || memchr(src, 0, len)) return false;
    memcpy(path, src, len);
    path[len] = 0;
    return true;
}

static int write_all(int fd, const uint8_t *bytes, size_t length) {
    while (length) {
        ssize_t n = write(fd, bytes, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return errno ? errno : EIO;
        length -= (size_t)n;
        bytes += n;
    }
    return 0;
}

static bool content_matches(int fd, const uint8_t *old, size_t count) {
    struct stat info;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size != (off_t)count) return false;
    uint8_t block[8192];
    while (count > 0) {
        ssize_t n = read(fd, block, count < sizeof block ? count : sizeof block);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0 || memcmp(old, block, n) != 0) return false;
        count -= (size_t)n;
        old += n;
    }
    return true;
}

// mode 0 = private state, 1 = edit existing config target, 2 = create only.
// Resolve a config symlink once, lock its directory and compare the old
// contents inside the lock. State writes never follow a final symlink.
int32_t bc_atomic(const uint8_t *name, size_t n, const uint8_t *data, size_t len,
                  const uint8_t *old, size_t old_len, int32_t mode) {
    char path[PATH_MAX], parent[PATH_MAX], tmp[PATH_MAX];
    if (!path_from(name, n, path)) return EINVAL;
    if (mode == 1) {
        char real[PATH_MAX];
        if (!realpath(path, real)) return errno;
        strcpy(path, real);
    }
    strcpy(parent, path);
    char *slash = strrchr(parent, '/');
    if (slash) slash[slash == parent ? 1 : 0] = 0;
    else strcpy(parent, ".");
    int dir = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (dir < 0) return errno;
    int result = 0;
    if (flock(dir, LOCK_EX)) { result = errno; goto finish; }
    if (mode == 1) {
        int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
        if (fd < 0) { result = errno; goto finish; }
        bool ok = content_matches(fd, old, old_len);
        close(fd);
        if (!ok) { result = EAGAIN; goto finish; }
    }
    if (snprintf(tmp, sizeof tmp, "%s/.bloodcirculation.XXXXXX", parent) >= (int)sizeof tmp) {
        result = ENAMETOOLONG;
        goto finish;
    }
    int fd = mkostemp(tmp, O_CLOEXEC);
    if (fd < 0) { result = errno; goto finish; }
    if (fchmod(fd, 0600)) result = errno;
    if (!result) result = write_all(fd, data, len);
    if (!result && fsync(fd)) result = errno;
    if (close(fd) && !result) result = errno;
    if (!result) {
        if (mode == 2) {
            if (link(tmp, path)) result = errno;
        } else if (rename(tmp, path)) result = errno;
    }
    if (result || mode == 2) unlink(tmp);
    if (!result && fsync(dir) && errno != EINVAL) result = errno;
finish:
    close(dir);
    return result;
}

uint64_t bc_mtime(const uint8_t *name, size_t n) {
    char path[PATH_MAX];
    struct stat st;
    if (!path_from(name, n, path) || stat(path, &st)) return 0;
    return ((uint64_t)st.st_mtimespec.tv_sec * 1000000000ULL + st.st_mtimespec.tv_nsec) ^
        (uint64_t)st.st_ino ^ ((uint64_t)st.st_size << 32);
}

int32_t bc_private(const uint8_t *name, size_t n, int32_t created) {
    char path[PATH_MAX];
    if (!path_from(name, n, path)) return EINVAL;
    struct stat st;
    if (lstat(path, &st) || !S_ISDIR(st.st_mode) || st.st_uid != getuid()) return EPERM;
    if ((st.st_mode & 0777) == 0700) return 0;
    // A support override can name an existing unrelated directory. Never
    // change the permissions of a parent or an arbitrary existing folder.
    const char *base = strrchr(path, '/');
    if (!created && strcmp(base ? base + 1 : path, "bloodcirculation")) return EPERM;
    if (st.st_mode & 0022) return EPERM;
    return chmod(path, 0700) ? errno : 0;
}

int32_t bc_unlink(const uint8_t *name, size_t n) {
    char path[PATH_MAX];
    if (!path_from(name, n, path)) return EINVAL;
    return unlink(path) && errno != ENOENT ? errno : 0;
}

int32_t bc_append(const uint8_t *name, size_t n, const uint8_t *line, size_t len, uint64_t limit) {
    char path[PATH_MAX], prev[PATH_MAX];
    if (!path_from(name, n, path)) return EINVAL;
    struct stat st;
    if (limit && !lstat(path, &st) && S_ISREG(st.st_mode) && (uint64_t)st.st_size >= limit) {
        if (snprintf(prev, sizeof prev, "%s.1", path) >= (int)sizeof prev) return ENAMETOOLONG;
        if (rename(path, prev)) return errno;
    }
    int fd = open(path, O_CREAT | O_WRONLY | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0600);
    if (fd < 0) return errno;
    int result = fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 1 || fchmod(fd, 0600)
        ? EACCES : write_all(fd, line, len);
    close(fd);
    return result;
}

uint64_t bc_millis(int32_t wall) {
    return clock_gettime_nsec_np(wall ? CLOCK_REALTIME : CLOCK_MONOTONIC) / 1000000;
}

uint64_t bc_nanos(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC);
}
