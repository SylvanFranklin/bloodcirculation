// The bounded command queue has a single consumer (the Blood worker).
// Input producers, native invalidations, and socket readers never wait on AX.
#include "driver.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

enum { CAPACITY = 64, REQUEST = 4096, MAX_CLIENTS = 4, RESPONSE = 8*1024*1024 };
typedef struct {
    char *text;
    int type, fd;
    uint64_t deadline;
} Work;

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t available = PTHREAD_COND_INITIALIZER;
static Work jobs[CAPACITY];
// Only the worker touches this second FIFO. Keep the original request
// deadline, including time already spent behind another command. Waiting
// inputs must not prevent the survey that makes them safe to execute.
static Work held[CAPACITY];
static int held_head, held_count;
static uint64_t active_deadline;
static bool from_hold;
static int head, count, invalidated, origin, replying = -1;
static atomic_int clients, stopping;
static volatile sig_atomic_t interrupted;
static int listener = -1, agent_lock = -1;
static char socket_file[PATH_MAX];
static pthread_t acceptor;

static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC); }
static void on_signal(int sig) { (void)sig; interrupted = 1; }
void bc_signals(void) { signal(SIGINT, on_signal); signal(SIGTERM, on_signal); signal(SIGHUP, on_signal); }
int32_t bc_interrupted(void) { return interrupted; }

static bool send_bytes(int fd, const void *data, size_t n) {
    const uint8_t *p = data;
    while (n) {
        ssize_t k = send(fd, p, n, 0);
        if (k < 0 && errno == EINTR) continue;
        if (k <= 0) return false;
        p += k;
        n -= k;
    }
    return true;
}

static void respond(int fd, const void *text, size_t n) {
    send_bytes(fd, text, n);
    send_bytes(fd, "\n", 1);
    atomic_fetch_sub(&clients, 1);
    close(fd);
}

static void deny(int fd, const char *message) {
    send_bytes(fd, "error\n", 6);
    respond(fd, message, strlen(message));
}

static int queue(int kind, const char *text, int fd) {
    if (!text || strlen(text) > (kind == BC_SETTINGS ? 1024 * 1024 : REQUEST)) return -1;
    pthread_mutex_lock(&mutex);
    int rc = 0;
    if (stopping) rc = -1;
    else if (kind == BC_INVALIDATE) invalidated = 1;
    else if (kind == BC_PREVIEW && count && jobs[(head + count - 1) % CAPACITY].type == BC_PREVIEW) {
        // Only discard superseded live previews, never a completed gesture.
        Work *w = &jobs[(head + count - 1) % CAPACITY];
        char *copy = strdup(text);
        if (copy) { free(w->text); w->text = copy; }
    } else if (count == CAPACITY) rc = -1;
    else {
        char *copy = strdup(text);
        if (!copy) rc = -1;
        else {
            jobs[(head + count) % CAPACITY] = (Work) { copy, kind, fd, now_ns() + 5000000000ULL };
            ++count;
        }
    }
    pthread_cond_signal(&available);
    pthread_mutex_unlock(&mutex);
    return rc;
}

int bc_post(int kind, const char *text) { return queue(kind, text, -1); }

int bc_pending(void) {
    pthread_mutex_lock(&mutex);
    int n = count;
    pthread_mutex_unlock(&mutex);
    return n || interrupted;
}

int32_t bc_origin(void) { return origin; }
void bc_answer(const uint8_t *data, size_t n) {
    if (replying < 0) return;
    respond(replying, data, n);
    replying = -1;
}

int32_t bc_hold(const uint8_t *line, size_t n) {
    if (held_count == CAPACITY || !n || n > REQUEST ||
        (origin != BC_CLIENT && origin != BC_COMMAND)) return -1;
    char *text = strndup((const char *)line,n);
    if (!text) return -1;
    // An overview may open again between a completed scan and dispatch.
    if (from_hold) held_head = (held_head + CAPACITY - 1) % CAPACITY;
    int i = from_hold ? held_head : (held_head + held_count) % CAPACITY;
    held[i] = (Work){ text, origin, replying, active_deadline };
    ++held_count;
    replying = -1;
    return 0;
}

void bc_cancel_held(void) {
    while (held_count) {
        Work job = held[held_head];
        held_head = (held_head + 1) % CAPACITY;
        --held_count;
        if (job.fd >= 0) deny(job.fd, "agent paused or stopping");
        free(job.text);
    }
}

int64_t bc_next_held(int32_t ready) {
    while (held_count && !interrupted) {
        Work job = held[held_head];
        bool expired = now_ns() >= job.deadline;
        if (!expired && !ready) break;
        held_head = (held_head + 1) % CAPACITY;
        --held_count;
        if (expired) {
            if (job.fd >= 0) deny(job.fd, "desktop transition timed out");
            free(job.text);
            continue;
        }
        origin = job.type;
        replying = job.fd;
        active_deadline = job.deadline;
        from_hold = true;
        return bc_result(job.text);
    }
    return -1;
}

int64_t bc_receive(int32_t timeout) {
    from_hold = false;
    if (replying >= 0) { deny(replying, "command failed"); replying = -1; }
    origin = 0;
    pthread_mutex_lock(&mutex);
    if (!interrupted && !count && !invalidated && timeout > 0) {
        struct timespec delta = { timeout / 1000, (timeout % 1000) * 1000000 };
        pthread_cond_timedwait_relative_np(&available, &mutex, &delta);
    }
    if (interrupted) {
        interrupted = 0;
        origin = BC_COMMAND;
        pthread_mutex_unlock(&mutex);
        return bc_result(strdup("quit"));
    }
    if (count) {
        Work job = jobs[head];
        head = (head + 1) % CAPACITY;
        --count;
        pthread_mutex_unlock(&mutex);
        active_deadline = job.deadline;
        if (job.fd >= 0 && now_ns() > job.deadline) {
            deny(job.fd, "agent is busy");
            free(job.text);
            return bc_result(strdup(""));
        }
        origin = job.type;
        replying = job.fd;
        return bc_result(job.text);
    }
    if (invalidated) { origin = BC_INVALIDATE; invalidated = 0; }
    pthread_mutex_unlock(&mutex);
    return bc_result(strdup(""));
}

void bc_clear(void) {
    bc_cancel_held();
    Work pending[CAPACITY];
    pthread_mutex_lock(&mutex);
    int n = count;
    for (int i=0; i<n; ++i) pending[i] = jobs[(head + i) % CAPACITY];
    head = count = 0;
    pthread_mutex_unlock(&mutex);
    for (int i=0; i<n; ++i) {
        if (pending[i].fd >= 0) deny(pending[i].fd, "agent paused or stopping");
        free(pending[i].text);
    }
}

static void configure(int fd, int millis) {
    int yes = 1;
    struct timeval t = { millis/1000, (millis%1000)*1000 };
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, 0);
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof t);
}

static void *read_command(void *context) {
    int fd = (int)(intptr_t)context;
    char line[REQUEST+1];
    size_t used = 0;
    uint64_t start = now_ns();
    while (used < REQUEST && now_ns() < start + 250000000) {
        ssize_t n = recv(fd, line + used, REQUEST - used, 0);
        if (n <= 0 || memchr(line + used, 0, n)) break;
        char *end = memchr(line + used, '\n', n);
        if (end) {
            *end = 0;
            if (queue(BC_CLIENT, line, fd)) deny(fd, "Input queue full; command was not queued");
            return NULL;
        }
        used += n;
    }
    deny(fd, used >= REQUEST ? "control command is too large" : "invalid or incomplete command");
    return NULL;
}

static void *accept_loop(void *unused) {
    (void)unused;
    while (!stopping) {
        struct pollfd pfd = { listener, POLLIN, 0 };
        if (poll(&pfd, 1, 100) <= 0 || stopping) continue;
        int fd = accept(listener, NULL, NULL);
        if (fd < 0) continue;
        configure(fd, 250);
        uid_t uid;
        gid_t gid;
        int n = atomic_fetch_add(&clients, 1);
        if (getpeereid(fd, &uid, &gid) || uid != getuid() || n >= MAX_CLIENTS) {
            deny(fd, "control server busy");
            continue;
        }
        pthread_t reader;
        if (pthread_create(&reader, NULL, read_command, (void *)(intptr_t)fd)) deny(fd, "reader unavailable");
        else pthread_detach(reader);
    }
    return NULL;
}

static int address(const uint8_t *dir, size_t n, struct sockaddr_un *sa) {
    if (!n || n >= sizeof sa->sun_path || memchr(dir, 0, n)) return ENAMETOOLONG;
    memset(sa, 0, sizeof *sa);
    sa->sun_family = AF_UNIX;
    sa->sun_len = sizeof *sa;
    if (snprintf(sa->sun_path, sizeof sa->sun_path, "%.*s/control.sock", (int)n, dir) >= (int)sizeof sa->sun_path)
        return ENAMETOOLONG;
    return 0;
}

void bc_stop(void) {
    stopping = 1;
    if (listener >= 0) {
        shutdown(listener, SHUT_RDWR);
        pthread_join(acceptor, NULL);
        close(listener);
        listener = -1;
        unlink(socket_file);
    }
    bc_clear();
    if (agent_lock >= 0) { close(agent_lock); agent_lock = -1; }
}

int32_t bc_listen(const uint8_t *dir, size_t n) {
    struct sockaddr_un sa;
    int rc = address(dir, n, &sa);
    if (rc) return rc;
    if (agent_lock >= 0) return EBUSY;
    char name[PATH_MAX];
    snprintf(name, sizeof name, "%.*s/control.lock", (int)n, dir);
    int lock = open(name, O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK, 0600);
    if (lock < 0) return errno;
    struct stat st;
    if (fstat(lock, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_uid != getuid() ||
        fchmod(lock, 0600) || flock(lock, LOCK_EX|LOCK_NB)) { close(lock); return EBUSY; }
    if (!lstat(sa.sun_path, &st) && (!S_ISSOCK(st.st_mode) || st.st_uid != getuid() || unlink(sa.sun_path))) {
        close(lock);
        return EEXIST;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) { rc = errno; close(lock); return rc; }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    if (bind(fd, (void *)&sa, sizeof sa) || chmod(sa.sun_path, 0600) || listen(fd, 8)) {
        rc = errno;
        close(fd);
        close(lock);
        return rc;
    }
    strcpy(socket_file, sa.sun_path);
    stopping = 0;
    listener = fd;
    agent_lock = lock;
    rc = pthread_create(&acceptor, NULL, accept_loop, NULL);
    if (rc) {
        close(fd); close(lock); unlink(socket_file);
        listener = agent_lock = -1;
    }
    return rc;
}

int64_t bc_query(const uint8_t *dir, size_t n, const uint8_t *line, size_t len) {
    struct sockaddr_un sa;
    if (!len || len >= REQUEST || memchr(line, '\n', len) || memchr(line, 0, len) || address(dir,n,&sa)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    configure(fd, 6000);
    char *data = NULL;
    uid_t uid;
    gid_t gid;
    if (connect(fd, (void *)&sa, sizeof sa) || getpeereid(fd, &uid, &gid) || uid != getuid() ||
        !send_bytes(fd, line, len) || !send_bytes(fd, "\n", 1)) goto fail;
    shutdown(fd, SHUT_WR);
    size_t used = 0, room = 4096;
    data = malloc(room+1);
    if (!data) goto fail;
    while (used < RESPONSE) {
        ssize_t got = recv(fd, data+used, room-used, 0);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) goto fail;
        if (!got) {
            data[used] = 0;
            close(fd);
            return bc_result(data);
        }
        used += got;
        if (used == room) {
            room *= 2;
            char *next = realloc(data,room+1);
            if (!next) goto fail;
            data = next;
        }
    }
fail:
    close(fd);
    free(data);
    return -1;
}
