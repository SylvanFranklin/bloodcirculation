#import "Trackpad.h"
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>

static const double partialHold = .15, stale = .5, scrubHold = 4;
static const double releaseTail = .05, coastLimit = .6;
static const double engage = .015, scrollLock = .01;

BCSwipeOptions BCNormalizeSwipe(unsigned fingers, double percent, bool scrub) {
    return (BCSwipeOptions){fingers == 4 ? 4 : 3, percent >= 3 && percent <= 40 ? percent * .01 : .15, scrub};
}

static void expire(BCTrackpad *pad, double at) {
    BCScrollState *s = &pad->scroll;
    double limit = pad->phase == BCScrubbing ? scrubHold : stale;
    if (s->tracking && (at - s->last > limit || at + releaseTail < s->last ||
        (s->peeling && at - s->peel > partialHold))) *s = (BCScrollState){0};
    if (s->coast && (at - s->momentum > coastLimit || at + releaseTail < s->momentum)) {
        s->coast = false;
        if (!s->tracking) s->deliveredBegin = false;
    }
}

static void peel(BCScrollState *s, double at) {
    if (!s->peeling) { s->peeling = true; s->peel = at; }
}

static void coast(BCScrollState *s, double at) {
    *s = (BCScrollState){.deliveredBegin=s->deliveredBegin, .coast=true, .momentum=at};
}

void BCButtonDown(BCTrackpad *pad) {
    if (pad->count) pad->phase = BCDragging;
    pad->sliding = false;
    pad->scroll = (BCScrollState){0};
}

// A contact set can be incomplete even when all fingers remain down.
// Never move the scrub marker or compute a new centroid on such a frame.
BCTouchResult BCTouch(BCTrackpad *p, BCSwipeOptions o, BCContacts f) {
    double gap = f.time - p->last;
    bool active = p->phase == BCScrubbing;
    bool staleFrame = gap < 0 || gap > (active ? scrubHold : stale);
    bool replacement = f.fresh && f.count && p->count &&
        (f.count >= (p->count < 3 ? p->count : 3) || (active && f.count >= 2));
    BCTouchResult out = {0};
    if (replacement || staleFrame) {
        out.dismiss = active;
        *p = (BCTrackpad){0};
        active = false;
    }
    expire(p,f.time);
    BCScrollState *s = &p->scroll;
    if (f.fresh && f.count >= 2) *s = (BCScrollState){0};
    if (f.pointer) {
        out.dismiss |= active;
        BCButtonDown(p);
        if (f.count) p->phase = BCDragging;
    }
    p->last = f.time;
    if (s->tracking) s->last = f.time;
    if (f.count < p->count && !f.lifted) {
        if (!p->partial) p->partialAt = f.time;
        p->partial = true;
        if (f.time - p->partialAt < partialHold) {
            if (p->sliding && f.time - p->lastSlideNote >= .2) {
                p->lastSlideNote = f.time;
                out.slide = true;
            }
            return out;
        }
    }
    p->partial = false;
    out.accepted = true;
    unsigned prior = p->count;
    p->count = f.count;
    if (p->phase == BCDragging) {
        if (!f.count) p->phase = BCReady;
        return out;
    }
    // Track a possible macOS desktop slide independently of the configured
    // workspace gesture. A resting fourth finger must not release the hold.
    if (f.count == 3 || f.count == 4) {
        if (f.count != prior) { p->slideX = f.x; p->slideY = f.y; }
        double x = fabs(f.x-p->slideX), y = fabs(f.y-p->slideY);
        if (!p->sliding && x >= engage && x > y) {
            p->sliding = true;
            out.slide = true;
        }
    }
    if (p->sliding && (!f.count || f.time - p->lastSlideNote >= .2)) out.slide = true;
    if (out.slide) p->lastSlideNote = f.time;
    if (!f.count) p->sliding = false;

    if (f.count != o.fingers) {
        if (active) {
            out.dismiss = true;
            out.commit = f.count < o.fingers && (!f.count || f.lifted || gap <= stale);
            out.travel = p->travel;
            if (!out.commit) *s = (BCScrollState){0};
        }
        if (!f.count) {
            if (s->fired) coast(s,f.time);
            else if (!s->coast) *s = (BCScrollState){0};
            p->phase = BCReady;
        } else {
            if (s->fired) peel(s,f.time);
            else if (f.count >= 2 || s->tracking) *s = (BCScrollState){0};
            if (active || f.count > o.fingers || (prior == 4 && f.count == 3)) p->phase = BCSpent;
            else if (p->phase == BCPending) p->phase = BCReady;
        }
        return out;
    }
    if (p->phase == BCSpent) {
        if (s->fired) s->peeling = false;
        return out;
    }
    if (p->phase == BCReady) {
        p->phase = BCPending;
        p->startX = f.x;
        p->startY = f.y;
        p->travel = 0;
        *s = (BCScrollState){.tracking=true, .last=f.time, .coast=s->coast, .momentum=s->momentum};
        out.anchor = true;
        return out;
    }
    p->travel = f.x-p->startX;
    double dx = fabs(p->travel), dy = fabs(f.y-p->startY);
    if (o.scrub && !active && dy >= engage && dy > dx) {
        p->phase = BCSpent;
        *s = (BCScrollState){0};
        return out;
    }
    bool horizontal = dx >= 2*dy;
    if (active || (horizontal && dx + 1e-12 >= (o.scrub ? engage : o.threshold))) {
        p->phase = o.scrub ? BCScrubbing : BCSpent;
        out.preview = o.scrub;
        out.commit = !o.scrub;
        out.travel = p->travel;
        if (s->tracking) s->fired = true;
    }
    if (s->tracking) {
        s->horizontal = s->fired || (dx >= scrollLock && horizontal);
        s->vertical = !s->fired && dy >= scrollLock && dy > dx;
    }
    return out;
}

bool BCDropScroll(BCTrackpad *pad, double at, bool continuous, int phase, int momentum, double x, double y) {
    if (!continuous) return false;
    expire(pad,at);
    BCScrollState *s = &pad->scroll;
    if (momentum != kCGMomentumScrollPhaseNone) {
        // The previous swipe's momentum can end after the next one starts.
        if (s->coast) {
            if (momentum == kCGMomentumScrollPhaseEnd) s->coast = false;
            return true;
        }
        bool consume = s->fired;
        if (consume && momentum != kCGMomentumScrollPhaseEnd) coast(s,at);
        else *s = (BCScrollState){0};
        return consume;
    }
    bool begins = phase == kCGScrollPhaseMayBegin || phase == kCGScrollPhaseBegan;
    bool ends = phase == kCGScrollPhaseEnded || phase == kCGScrollPhaseCancelled;
    if (s->tracking) {
        if (phase && phase != kCGScrollPhaseMayBegin) s->coast = false;
        bool sideways = !s->vertical && x != 0 && fabs(x) >= 2*fabs(y);
        if (begins && (s->peeling || s->sawBegin || (phase == kCGScrollPhaseBegan && s->fired && !sideways))) {
            *s = (BCScrollState){0};
            return false;
        }
        if (phase == kCGScrollPhaseBegan) s->sawBegin = true;
        if (!s->vertical && phase == kCGScrollPhaseMayBegin) return true;
        // An app that saw a scroll begin must also receive its closing event.
        if (s->deliveredBegin && ends && x == 0 && y == 0) {
            s->deliveredBegin = false;
            peel(s,at);
            return false;
        }
        if (s->fired || s->horizontal || sideways) {
            if (ends) peel(s,at);
            return true;
        }
        if (phase == kCGScrollPhaseBegan) s->deliveredBegin = true;
        if (ends) s->deliveredBegin = false;
    } else if (s->coast) {
        if (ends) {
            bool deliver = s->deliveredBegin && x == 0 && y == 0;
            if (deliver) s->deliveredBegin = false;
            return !deliver;
        }
        if (phase == kCGScrollPhaseChanged && at - s->momentum <= releaseTail) return true;
        *s = (BCScrollState){0};
    }
    return false;
}
