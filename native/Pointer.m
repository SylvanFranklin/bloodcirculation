#import "Circulation.h"
#import "Trackpad.h"
#import <unistd.h>

// The event tap retains only pointer position and modifier state. Text and
// unrelated keys never enter the input queue. All callbacks run on main.
static CFMachPortRef tap;
static CFRunLoopSourceRef source;
static BCDict model, settings, features;
static NSDictionary<NSNumber *,BCDict> *visible;
static BOOL releaseTab, overlay, tracked, moving, skipDrag;
static NSTimeInterval lastKey, lastPreview, lastMove;
static NSUInteger hoverTicket, overlayTicket;
static CGPoint down, lastPoint;
static CGRect starting, path;
static NSNumber *dragged;
static unsigned pointerMask;
static BCTrackpad pad;
static NSSet *touchIDs;
static CGPoint swipePointer;
static double natural;
static unsigned long long generation;

static NSTimeInterval now(void) { return NSProcessInfo.processInfo.systemUptime; }
static BOOL lab(NSString *key) { return [features[key] boolValue]; }

static unsigned mask(CGEventFlags f) {
    return ((f & kCGEventFlagMaskAlternate) ? 1 : 0) | ((f & kCGEventFlagMaskShift) ? 2 : 0) |
           ((f & kCGEventFlagMaskControl) ? 4 : 0) | ((f & kCGEventFlagMaskCommand) ? 8 : 0);
}

static void gesture(BCDict report, BOOL preview) {
    BCPost(preview ? BC_PREVIEW : BC_POINTER,BCJSON(report));
}

// Hit test WindowServer's stack only at click/hover boundaries. A foreground
// unmanaged surface is an occluder, never a reason to focus the tile beneath.
static NSNumber *under(CGPoint p) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,kCGNullWindowID));
    for (BCDict info in windows) {
        if ([info[(__bridge NSString *)kCGWindowAlpha] doubleValue] < .04) continue;
        NSInteger layer = [info[(__bridge NSString *)kCGWindowLayer] integerValue];
        if (layer < 0 || layer > 101 || !CGRectContainsPoint(BCServerFrame(info),p)) continue;
        if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] == getpid() && layer > 0) continue;
        NSNumber *key = info[(__bridge NSString *)kCGWindowNumber];
        return visible[key] ? key : nil;
    }
    return nil;
}

static CGRect serverFrame(NSNumber *wid) {
    for (BCDict info in BCServerItems(@[wid])) {
        if ([info[(__bridge NSString *)kCGWindowNumber] isEqual:wid]) return BCServerFrame(info);
    }
    return CGRectZero;
}

static void showAtPointer(void) {
    if (BCPointerInPanels() || tracked || BCSwitchActive()) return;
    NSNumber *key = under(BCPointer());
    NSNumber *slot = key ? visible[key][@"slot"] : model[@"focused"];
    if (slot.unsignedLongLongValue) BCShowOverlay(slot);
}
static void dismissOverlay(void) {
    ++overlayTicket;
    if (overlay) { overlay = NO; BCShowOverlay(nil); }
}
static void modifiers(CGEventFlags flags) {
    pointerMask = mask(flags);
    if (BCSwitchActive() && !(pointerMask & 8)) BCSwitchKey(@"release");
    if (pointerMask == 1 && IsSecureEventInputEnabled()) {
        BCSecureInputNotice();
        BCPost(BC_SYSTEM,@"secure-blocked");
    }
    if (!lab(@"window_overlay") || tracked || pointerMask != ([model[@"modifier"] unsignedIntValue] | 2)) {
        dismissOverlay();
        return;
    }
    NSUInteger ticket = ++overlayTicket;
    double delay = now() - lastKey < 2 ? .32 : .15;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (ticket == overlayTicket && tap && !tracked && !BCRecording() && !BCPracticing() && !BCSwitchActive()) {
            overlay = YES;
            showAtPointer();
        }
    });
}

static void hovered(CGPoint p) {
    lastPoint = p;
    NSTimeInterval t = now();
    if (t-lastMove < .025) return;
    lastMove = t;
    if (overlay) { showAtPointer(); return; }
    if (!lab(@"focus_follows_mouse") || tracked || pointerMask || BCSwitchActive() ||
        [NSEvent pressedMouseButtons] || NSApp.modalWindow) return;
    NSUInteger ticket = ++hoverTicket;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (!tap || tracked || ticket != hoverTicket || pointerMask || BCPointerInPanels() ||
            BCSwitchActive() || BCRecording() || !lab(@"focus_follows_mouse")) return;
        NSNumber *wid = under(lastPoint);
        BCDict c = visible[wid ?: @0];
        if (![c[@"mode"] isEqual:@"tile"] || [c[@"slot"] isEqual:model[@"focused"]]) return;
        gesture(@{@"kind":@"hover", @"window":wid},NO);
    });
}

static void cancelDrag(void) {
    if (moving && dragged) gesture(@{@"kind":@"cancel", @"window":dragged},NO);
    tracked = moving = skipDrag = NO;
    dragged = nil;
    ++hoverTicket;
}

static void startMouse(CGEventRef event, CGPoint p) {
    if (BCPointerInPanels()) return;
    dismissOverlay();
    cancelDrag();
    NSNumber *key = under(p);
    if (!key) return;
    BCDict client = visible[key];
    if ((CGEventGetFlags(event) & kCGEventFlagMaskAlternate) && [model[@"keep_visible"] boolValue] &&
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != [client[@"window"][@"app"][@"pid"] intValue]) {
        CGEventSetFlags(event,CGEventGetFlags(event) & ~kCGEventFlagMaskAlternate);
    }
    down = p;
    dragged = key;
    starting = BCRect(client[@"frame"]);
    path = CGRectMake(p.x,p.y,1,1);
    tracked = !CGRectIsEmpty(starting);
}

static void mouseDrag(CGPoint p, BOOL end) {
    if (!tracked || !dragged) return;
    path = CGRectUnion(path,CGRectMake(p.x,p.y,1,1));
    if (end && !moving && path.size.width < 4 && path.size.height < 4) {
        cancelDrag();
        BCWake();
        return;
    }
    if (!end && (now()-lastPreview < .030 || (fabs(p.x-down.x) < 4 && fabs(p.y-down.y) < 4))) return;
    if (skipDrag) { if (end) cancelDrag(); return; }
    lastPreview = now();
    CGRect f = serverFrame(dragged);
    BOOL resized = fabs(f.size.width-starting.size.width) > 3 || fabs(f.size.height-starting.size.height) > 3;
    BOOL moved = fabs(f.origin.x-starting.origin.x) > 3 || fabs(f.origin.y-starting.origin.y) > 3;
    if (!CGRectIsEmpty(f) && (moved || resized)) {
        moving = YES;
        if (!resized || end) {
            NSString *kind = end ? (resized ? @"size" : @"drop") : @"preview";
            gesture(@{@"kind":kind,@"window":dragged,@"x":@(llround(p.x)),@"y":@(llround(p.y)),
                      @"frame":BCFrame(f),@"path":BCFrame(path)},!end);
        }
        if (end) moving = NO;
    }
    if (end) { cancelDrag(); BCWake(); }
}

static void resetSwipe(void) {
    if (pad.phase == BCScrubbing) BCScrub(nil);
    pad = (BCTrackpad){0};
    touchIDs = nil;
}

static void pressPointer(void) {
    if (pad.phase == BCScrubbing) BCScrub(nil);
    BCButtonDown(&pad);
}

BOOL BCActiveScrub(NSNumber *serial) {
    return pad.phase == BCScrubbing && serial.unsignedLongLongValue == generation;
}

static void touchFrame(CGEventRef event) {
    NSEvent *e = [NSEvent eventWithCGEvent:event];
    if (!e || e.type != NSEventTypeGesture) return;
    NSSet<NSTouch *> *contacts = [e touchesMatchingPhase:NSTouchPhaseTouching inView:nil];
    BOOL lifted = [e touchesMatchingPhase:NSTouchPhaseEnded | NSTouchPhaseCancelled inView:nil].count > 0;
    NSUInteger n = contacts.count, began = 0;
    NSMutableSet *ids = n ? [NSMutableSet setWithCapacity:n] : nil;
    double x = 0, y = 0;
    for (NSTouch *touch in contacts) {
        x += touch.normalizedPosition.x;
        y += touch.normalizedPosition.y;
        if (touch.phase == NSTouchPhaseBegan) ++began;
        if (touch.identity) [ids addObject:touch.identity];
    }
    BOOL fresh = n && (began == n || (touchIDs.count && ids.count == n && ![touchIDs intersectsSet:ids]));
    BOOL held = tracked || NSEvent.pressedMouseButtons || BCSwitchActive() || BCPracticing() || BCRecording();
    BOOL enabled = [settings[@"trackpad_swipe"] boolValue];
    BCSwipeOptions o = BCNormalizeSwipe([settings[@"trackpad_swipe_fingers"] unsignedIntValue],
        [settings[@"trackpad_swipe_threshold"] doubleValue],enabled && lab(@"swipe_scrub"));
    BCContacts f = {now(), n ? x/n : 0, n ? y/n : 0, (unsigned)n, fresh, lifted, held};
    BCTouchResult r = BCTouch(&pad,o,f);
    if (r.accepted) touchIDs = ids;
    if (r.slide) BCPost(BC_SYSTEM,@"slide");
    if (r.dismiss) BCScrub(nil);
    if (!enabled) return;
    if (r.anchor) {
        ++generation;
        id preference = [NSUserDefaults.standardUserDefaults objectForKey:@"com.apple.swipescrolldirection"];
        natural = (!preference || [preference boolValue]) ? -1 : 1;
        swipePointer = CGEventGetLocation(event);
    }
    if (r.commit || r.preview) {
        gesture(@{@"kind":r.preview ? @"scrub" : @"swipe", @"x":@(llround(swipePointer.x)),
                  @"y":@(llround(swipePointer.y)),@"amount":@(llround(r.travel * natural * 10000)),
                  @"generation":@(generation)},r.preview);
    }
}

static BOOL dropScroll(CGEventRef event) {
    if (![settings[@"trackpad_swipe"] boolValue] || ![settings[@"trackpad_swipe_suppress_scroll"] boolValue] ||
        !CGEventGetIntegerValueField(event,kCGScrollWheelEventIsContinuous)) return NO;
    double x = CGEventGetDoubleValueField(event,kCGScrollWheelEventPointDeltaAxis2);
    double y = CGEventGetDoubleValueField(event,kCGScrollWheelEventPointDeltaAxis1);
    if (!x && !y) {
        x = CGEventGetDoubleValueField(event,kCGScrollWheelEventFixedPtDeltaAxis2);
        y = CGEventGetDoubleValueField(event,kCGScrollWheelEventFixedPtDeltaAxis1);
    }
    return BCDropScroll(&pad,now(),true,(int)CGEventGetIntegerValueField(event,kCGScrollWheelEventScrollPhase),
        (int)CGEventGetIntegerValueField(event,kCGScrollWheelEventMomentumPhase),x,y);
}

static BOOL startKey(CGEventRef event) {
    CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode);
    unsigned flags = mask(CGEventGetFlags(event));
    lastKey = now();
    dismissOverlay();
    ++hoverTicket;
    if (tracked && (flags || code == kVK_Escape)) {
        skipDrag = YES;
        if (moving && dragged) gesture(@{@"kind":@"cancel",@"window":dragged},NO);
        moving = NO;
    }
    if (BCPracticing()) return NO;
    if (BCRecording()) {
        if (NSApp.active) { BCRecordKey(code,flags); return YES; }
        return NO;
    }
    if (!lab(@"command_tab") || releaseTab) return NO;
    if (code == kVK_Tab && (flags & 13) == 8) {
        BCSwitchKey((flags & 2) ? @"previous" : @"next");
        return BCSwitchActive();
    }
    if (!BCSwitchActive()) return NO;
    if (code == kVK_Escape) { BCSwitchKey(@"cancel"); return YES; }
    NSString *action = @{@123:@"left", @124:@"right", @125:@"down", @126:@"up",
                         @18:@"1",@19:@"2",@20:@"3",@21:@"4",@23:@"5",@22:@"6",@26:@"7",@28:@"8",@25:@"9"}[@(code)];
    if (!action) {
        NSString *ch = BCKeyName(code,NO);
        if ([ch isEqual:@"`"]) action = (flags & 2) ? @"window-prev" : @"window-next";
        else if ([ch isEqual:@"h"] && (flags & 2)) action = @"hide";
        else action = @{@"h":@"left",@"l":@"right",@"j":@"down",@"k":@"up",
                        @"d":@"filter",@"m":@"bring",@"f":@"float",@"q":@"quit"}[ch];
    }
    if (!action) return NO;
    BCSwitchKey(action);
    return YES;
}

static CGEventRef onEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    (void)proxy; (void)context;
    @autoreleasepool {
        @try {
            if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
                cancelDrag(); dismissOverlay(); resetSwipe();
                if (BCSwitchActive()) BCSwitchKey(@"cancel");
                if (tap) CGEventTapEnable(tap,true);
                BCPost(BC_SYSTEM,type == kCGEventTapDisabledByTimeout ? @"tap-timeout" : @"tap-input");
                return event;
            }
            if (!event || !tap || BCScene || BCSleeping || BCOverview) return event;
            if (type == (CGEventType)NSEventTypeGesture) touchFrame(event);
            else switch (type) {
                case kCGEventRightMouseDown: case kCGEventOtherMouseDown: pressPointer(); break;
                case kCGEventLeftMouseDown: pressPointer(); startMouse(event,CGEventGetLocation(event)); break;
                case kCGEventLeftMouseDragged: mouseDrag(CGEventGetLocation(event),NO); break;
                case kCGEventLeftMouseUp: mouseDrag(CGEventGetLocation(event),YES); break;
                case kCGEventMouseMoved:
                    if (lab(@"focus_follows_mouse") || overlay) hovered(CGEventGetLocation(event));
                    break;
                case kCGEventFlagsChanged: modifiers(CGEventGetFlags(event)); break;
                case kCGEventKeyDown:
                    if (startKey(event)) return NULL;
                    break;
                case kCGEventScrollWheel:
                    if (dropScroll(event)) return NULL;
                    break;
                default: break;
            }
        } @catch (NSException *exception) { (void)exception; }
    }
    return event;
}

void BCApplyInputState(BCDict state) {
    if (![settings[@"trackpad_swipe_fingers"] isEqual:state[@"prefs"][@"trackpad_swipe_fingers"]] ||
        ![settings[@"trackpad_swipe"] isEqual:state[@"prefs"][@"trackpad_swipe"]] ||
        lab(@"swipe_scrub") != [state[@"labs"][@"swipe_scrub"] boolValue]) resetSwipe();
    model = state;
    settings = model[@"prefs"];
    if (![features[@"command_tab"] boolValue] && [model[@"labs"][@"command_tab"] boolValue]) releaseTab = NO;
    features = model[@"labs"];
    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    for (BCDict c in model[@"clients"]) if ([c[@"shown"] boolValue]) targets[c[@"window"][@"window_id"]] = c;
    visible = targets;
    if (!lab(@"window_overlay")) dismissOverlay();
    if (!lab(@"command_tab") && BCSwitchActive()) BCSwitchKey(@"cancel");
}

void BCReleaseCommandTab(void) {
    releaseTab = YES;
    if (BCSwitchActive()) BCSwitchKey(@"cancel");
}

BOOL BCEnablePointer(void) {
    if (tap) return YES;
    if (BCScene) return NO;
    CGEventMask events = CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventLeftMouseUp)|
        CGEventMaskBit(kCGEventRightMouseDown)|CGEventMaskBit(kCGEventOtherMouseDown)|
        CGEventMaskBit(kCGEventLeftMouseDragged)|CGEventMaskBit(kCGEventMouseMoved)|CGEventMaskBit(kCGEventFlagsChanged)|
        CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventScrollWheel)|CGEventMaskBit(NSEventTypeGesture);
    tap = CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,kCGEventTapOptionDefault,events,onEvent,NULL);
    if (!tap) return NO;
    source = CFMachPortCreateRunLoopSource(NULL,tap,0);
    if (!source) { CFRelease(tap); tap = NULL; return NO; }
    CFRunLoopAddSource(CFRunLoopGetMain(),source,kCFRunLoopCommonModes);
    CGEventTapEnable(tap,true);
    releaseTab = NO;
    return YES;
}

void BCCancelPointer(void) {
    cancelDrag(); dismissOverlay(); resetSwipe();
    if (BCSwitchActive()) BCSwitchKey(@"cancel");
    BCPreview(nil);
}

void BCDisablePointer(void) {
    if (tap) {
        CGEventTapEnable(tap,false);
        CFRunLoopRemoveSource(CFRunLoopGetMain(),source,kCFRunLoopCommonModes);
        CFMachPortInvalidate(tap);
        CFRelease(tap); CFRelease(source);
        tap = NULL; source = NULL;
    }
    BCCancelPointer();
    BCReleaseCommandTab();
    visible = nil; model = settings = features = nil;
}
