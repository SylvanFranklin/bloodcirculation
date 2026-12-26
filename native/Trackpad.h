#ifndef BLOODCIRCULATION_TRACKPAD_H
#define BLOODCIRCULATION_TRACKPAD_H

#include <stdbool.h>

// The event tap must decide synchronously whether macOS should receive a
// scroll event. All state lives on the main thread. Only recognized actions
// and preview distances go to the Blood worker.
typedef struct {
    unsigned fingers;
    double threshold;
    bool scrub;
} BCSwipeOptions;

typedef struct {
    double time, x, y;
    unsigned count;
    bool fresh, lifted, pointer;
} BCContacts;

typedef enum { BCReady, BCPending, BCScrubbing, BCSpent, BCDragging } BCTouchState;

typedef struct {
    double last, peel, momentum;
    bool tracking, peeling, fired, horizontal, vertical;
    bool coast, sawBegin, deliveredBegin;
} BCScrollState;

typedef struct {
    BCTouchState phase;
    unsigned count;
    double last, partialAt, startX, startY, travel;
    bool partial, sliding;
    double slideX, slideY, lastSlideNote;
    BCScrollState scroll;
} BCTrackpad;

typedef struct {
    bool accepted, anchor, slide, preview, dismiss, commit;
    double travel;
} BCTouchResult;

BCSwipeOptions BCNormalizeSwipe(unsigned fingers, double percent, bool scrub);
BCTouchResult BCTouch(BCTrackpad *pad, BCSwipeOptions options, BCContacts frame);
void BCButtonDown(BCTrackpad *pad);
bool BCDropScroll(BCTrackpad *pad, double at, bool continuous, int phase, int momentum, double x, double y);
#endif
