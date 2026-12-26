// These tests use synthetic contact summaries. They never install an event tap.
#import "../native/Trackpad.h"
#import <CoreGraphics/CoreGraphics.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>

static BCTrackpad pad;
static BCSwipeOptions options;

static BCTouchResult touch(double at, unsigned n, double x, double y, bool lifted, bool fresh) {
    return BCTouch(&pad,options,(BCContacts){at,x,y,n,fresh,lifted,false});
}

static void begin(unsigned fingers, double threshold, bool scrub) {
    pad = (BCTrackpad){0};
    options = BCNormalizeSwipe(fingers,threshold,scrub);
    BCTouchResult r = touch(1,fingers,.5,.5,false,true);
    assert(r.accepted && r.anchor && !r.slide && !r.commit && !r.preview);
}
static bool wheel(double time, int phase, int momentum, double x, double y) {
    return BCDropScroll(&pad,time,true,phase,momentum,x,y);
}

static void steps(void) {
    begin(3,15,false);
    assert(!touch(1.01,0,0,0,false,false).accepted);
    assert(!touch(1.05,2,.05,.35,false,false).accepted);
    BCTouchResult r = touch(1.1,3,.42,.51,false,false);
    assert(r.slide && !r.commit);
    assert(touch(1.2,3,.35,.52,false,false).commit);
    assert(!touch(1.3,3,.78,.5,false,false).commit);
    assert(touch(1.4,0,0,0,true,false).slide);
    assert(touch(1.45,3,.6,.5,false,true).anchor);
    assert(!touch(1.46,3,.4,.65,false,false).commit);
    assert(touch(1.48,3,.4,.52,false,false).commit);
    assert(touch(1.49,3,.7,.7,false,true).anchor);
    begin(4,3,false);
    assert(touch(1.05,4,.54,.5,false,false).commit);
    begin(3,15,false);
    assert(!touch(1.1,4,.5,.5,false,false).commit);
    assert(touch(1.2,4,.18,.5,false,false).slide);
    assert(!touch(1.3,3,.2,.5,true,false).commit);
    assert(!touch(1.4,3,.8,.5,false,false).commit);
    assert(!wheel(1.4,2,0,30,0));
    begin(3,15,false);
    assert(!touch(1.1,0,0,0,false,false).accepted);
    assert(touch(1.26,0,0,0,false,false).accepted);
    assert(touch(1.3,3,.8,.5,false,false).anchor);
    assert(touch(2.1,3,.4,.5,false,false).anchor);
    BCButtonDown(&pad);
    assert(!touch(2.2,3,.8,.5,false,false).commit);
    assert(!wheel(2.25,2,0,40,0));
    assert(!touch(2.3,0,0,0,true,false).slide);
    assert(touch(2.4,3,.8,.5,false,true).anchor);
}

static void scrubs(void) {
    begin(3,15,true);
    assert(touch(1.02,3,.47,.5,false,false).preview);
    assert(touch(1.2,3,.12,.5,false,false).preview);
    assert(!touch(1.21,2,.7,.9,false,false).accepted);
    BCTouchResult r = touch(3.1,2,.8,.9,true,false);
    assert(r.commit && r.dismiss && !r.preview && fabs(r.travel+.38) < 1e-9);
    assert(!touch(3.2,0,0,0,true,false).commit);
    assert(wheel(3.25,0,1,10,0));
    begin(3,15,true);
    assert(touch(1.1,3,.8,.5,false,false).preview);
    r = touch(1.15,4,.9,.5,false,false);
    assert(r.dismiss && !r.commit);
    assert(!wheel(1.2,0,1,7,0));
    begin(4,6,true);
    assert(touch(1.1,4,.35,.5,false,false).preview);
    assert(touch(1.2,4,.56,.6,false,false).preview);
    r = touch(1.3,0,0,0,true,false);
    assert(r.commit && r.dismiss && fabs(r.travel-.06) < 1e-9);
    begin(3,15,true);
    assert(touch(1.1,3,.8,.5,false,false).preview);
    r = touch(5.11,0,0,0,true,false);
    assert(r.dismiss && !r.commit && !wheel(5.12,0,1,30,0));
    begin(3,15,true);
    assert(touch(1.1,3,.8,.5,false,false).preview);
    r = touch(1.2,2,.9,.5,false,true);
    assert(r.dismiss && !r.commit && !wheel(1.3,1,0,8,0));
    begin(3,15,true);
    assert(!touch(1.02,3,.5,.53,false,false).preview);
    assert(!touch(1.15,3,.7,.53,false,false).preview);
    assert(!wheel(1.16,2,0,7,0));
}

static void scrolls(void) {
    begin(3,15,false);
    assert(!BCDropScroll(&pad,1.005,false,2,0,8,0));
    assert(wheel(1.01,kCGScrollPhaseMayBegin,0,0,0));
    assert(!wheel(1.02,1,0,5,5));
    assert(touch(1.1,3,.2,.5,false,false).commit);
    assert(wheel(1.13,2,0,8,1));
    assert(!wheel(1.15,4,0,0,0));
    touch(1.16,2,.5,.5,true,false);
    assert(wheel(1.18,2,0,3,0));
    touch(1.19,0,0,0,true,false);
    assert(wheel(1.22,2,0,3,1));
    assert(wheel(1.3,0,1,3,0));
    assert(wheel(1.4,0,2,3,0));
    assert(wheel(1.5,0,3,0,0));
    assert(!wheel(1.52,0,1,3,0));
    begin(4,25,false);
    touch(1.01,4,.5,.7,false,false);
    assert(!wheel(1.02,2,0,3,1));
    assert(!wheel(1.03,1,0,0,2));
    begin(3,15,false);
    touch(1.1,3,.52,.5,false,false);
    assert(wheel(1.12,2,0,3,0));
    touch(1.13,0,0,0,true,false);
    assert(!wheel(1.14,0,1,3,0));
    begin(3,15,false);
    touch(1.1,3,.27,.5,false,false);
    touch(1.13,0,0,0,true,false);
    assert(!wheel(1.15,1,0,3,0));
    assert(!wheel(1.25,0,1,3,0));
    begin(3,15,false);
    touch(1.1,3,.27,.5,false,false);
    touch(1.13,2,.2,.5,true,false);
    assert(!wheel(1.29,2,0,6,0));
    begin(3,15,false);
    touch(1.1,3,.23,.5,false,false);
    touch(1.15,0,0,0,true,false);
    assert(!wheel(1.76,0,2,5,2));
    begin(3,15,false);
    assert(touch(1.1,3,.22,.5,false,false).commit);
    touch(1.15,0,0,0,true,false);
    assert(touch(1.22,3,.42,.5,false,false).anchor);
    assert(wheel(1.23,0,3,0,0));
    assert(wheel(1.26,1,0,9,0));
}
int main(void) {
    steps();
    scrubs();
    scrolls();
    puts("PASS trackpad steps, partial reports, Space slides, scrub reversal, lifts, drag and scroll suppression");
}
