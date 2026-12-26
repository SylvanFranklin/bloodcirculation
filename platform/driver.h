#ifndef BLOODCIRCULATION_DRIVER_H
#define BLOODCIRCULATION_DRIVER_H

#include <stdint.h>
#include <stddef.h>

// Values, never Objective-C objects or pointers into Blood's heap, cross the
// worker boundary. A wake without a payload may be coalesced.
enum { BC_CLIENT = 1, BC_COMMAND, BC_INVALIDATE, BC_POINTER, BC_SYSTEM, BC_SETTINGS, BC_PREVIEW };
typedef struct {
    int (*post)(int kind, const char *text);
    int (*pending)(void);
    int (*worker)(void);
} BCCallbacks;

typedef char *(*BCRequest)(const char *op, const char *input);
typedef int (*BCMain)(const BCCallbacks *callbacks, const char *scene);

int bc_post(int kind, const char *text);
int bc_pending(void);
int64_t bc_result(char *owned);
#endif
