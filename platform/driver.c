// ABI boundary for the optional AppKit adapter. CLI configuration and replay
// never initialize AppKit or load its frameworks.
#include "driver.h"
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static _Thread_local char *reply;
static pthread_once_t loaded = PTHREAD_ONCE_INIT;
static BCRequest request_native;
static BCMain app_main;

static void load_adapter(void) {
    char exe[PATH_MAX], path[PATH_MAX], base[PATH_MAX];
    uint32_t n = sizeof exe;
    if (_NSGetExecutablePath(exe, &n) || !realpath(exe, base)) return;
    char *name = strrchr(base, '/');
    if (!name) return;
    *name = 0;
    const char *where = strstr(base, "/Contents/MacOS") ? "../Frameworks/" : "";
    if (snprintf(path, sizeof path, "%s/%slibCirculation.dylib", base, where) >= (int)sizeof path) return;
    void *lib = dlopen(path, RTLD_LOCAL | RTLD_NOW);
    if (!lib) return;
    request_native = (BCRequest)dlsym(lib, "circulation_request");
    app_main = (BCMain)dlsym(lib, "circulation_main");
}

int64_t bc_result(char *owned) {
    free(reply);
    reply = owned;
    return owned ? (int64_t)strlen(owned) : -1;
}

int32_t bc_take(uint8_t *dst, size_t count) {
    if (!reply || strlen(reply) != count) return -1;
    if (count) memcpy(dst, reply, count);
    free(reply);
    reply = NULL;
    return 0;
}

int64_t bc_submit(const uint8_t *op, size_t n, const uint8_t *data, size_t len) {
    pthread_once(&loaded, load_adapter);
    if (!request_native || !n || n >= 80 || memchr(op, 0, n) || (len && memchr(data, 0, len))) return -1;
    char key[80];
    memcpy(key, op, n);
    key[n] = 0;
    char *body = len ? strndup((const char *)data, len) : strdup("");
    if (!body) return -1;
    char *result = request_native(key, body);
    free(body);
    return bc_result(result);
}


// A direct reference roots the exported worker under release dead stripping.
// Standalone Blood test executables omit non-test exports, so supply a weak
// failure only for those binaries. The app build verifies a strong symbol.
__attribute__((weak, noinline)) int32_t bc_worker(void) { return 125; }

int32_t bc_run(const uint8_t *scene, size_t n) {
    pthread_once(&loaded, load_adapter);
    if (!app_main || n > 4194304 || (n && memchr(scene, 0, n))) return -1;
    char *name = n ? strndup((const char *)scene, n) : strdup("");
    if (!name) return -1;
    BCCallbacks callbacks = { bc_post, bc_pending, bc_worker };
    int ret = app_main(&callbacks, name);
    free(name);
    return ret;
}

int32_t bc_agent(void) {
    const char *p = getprogname();
    return p && !strcmp(p, "bloodcirculation-agent");
}
