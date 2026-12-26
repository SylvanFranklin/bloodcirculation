#import "Circulation.h"
#import <dlfcn.h>
#import <unistd.h>
#import <stdatomic.h>

static const float kReadTimeout = .14f;
static const float kWriteTimeout = .20f;
typedef AXError (*WindowNumberFn)(AXUIElementRef, CGWindowID *);

static WindowNumberFn windowNumber(void) {
    static dispatch_once_t once;
    static WindowNumberFn function;
    dispatch_once(&once, ^{
        function = (WindowNumberFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    });
    return function;
}
CGWindowID BCWindowNumber(AXUIElementRef window) {
    CGWindowID number = 0;
    WindowNumberFn fn = windowNumber();
    return window && fn && !fn(window, &number) ? number : 0;
}
BOOL BCElement(id obj) { return obj && CFGetTypeID((__bridge CFTypeRef)obj) == AXUIElementGetTypeID(); }

static id attr(AXUIElementRef e, NSString *key, AXError *failure) {
    CFTypeRef value = NULL;
    AXError error = AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)key, &value);
    if (failure) *failure = error;
    return CFBridgingRelease(value);
}
id BCAttribute(AXUIElementRef e, NSString *key) { return attr(e, key, NULL); }

static BOOL unpack(id raw, AXValueType kind, void *value) {
    return raw && CFGetTypeID((__bridge CFTypeRef)raw) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)raw,kind,value);
}

NSArray *BCServerList(void) {
    return CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll | kCGWindowListExcludeDesktopElements,
                                                        kCGNullWindowID));
}

// WindowServer can describe a small set directly. The API takes unboxed
// CGWindowID values in a CFArray with NULL retain/release callbacks.
NSArray *BCServerItems(NSArray<NSNumber *> *numbers) {
    if (!numbers.count) return @[];
    CFMutableArrayRef ids = CFArrayCreateMutable(NULL,(CFIndex)numbers.count,NULL);
    if (!ids) return @[];
    for (NSNumber *value in numbers) {
        uint32_t wid = value.unsignedIntValue;
        if (wid) CFArrayAppendValue(ids,(const void *)(uintptr_t)wid);
    }
    NSArray *items = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(ids));
    CFRelease(ids);
    return items ?: @[];
}

CGRect BCServerFrame(BCDict info) {
    CGRect frame = CGRectZero;
    id bounds = info[(__bridge NSString *)kCGWindowBounds];
    if (bounds) CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &frame);
    return frame;
}

static NSArray *attributes(void) {
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"AXRole", @"AXSubrole", @"AXMinimized", @"AXFullScreen", @"AXPosition", @"AXSize",
                 @"AXFullScreenButton", @"AXZoomButton", @"AXCloseButton", @"AXModal", @"AXTitle",
                 @"AXDocument", @"AXIdentifier", @"AXCancelButton", @"AXDefaultButton",
                 @"AXTitleUIElement", @"AXMinimizeButton"];
    });
    return keys;
}

static BOOL enabled(id button) {
    if (!BCElement(button)) return NO;
    id on = BCAttribute((__bridge AXUIElementRef)button,@"AXEnabled");
    return [on isKindOfClass:NSNumber.class] && [on boolValue];
}

static NSInteger button(id obj, BOOL checkEnabled) {
    return BCElement(obj) ? ((!checkEnabled || enabled(obj)) ? 2 : 1) : 0;
}

static BOOL truth(id value) { return [value isKindOfClass:NSNumber.class] && [value boolValue]; }

static BOOL messagingError(AXError value) {
    return value == kAXErrorCannotComplete || value == kAXErrorInvalidUIElement || value == kAXErrorAPIDisabled;
}

static BCDict readWindow(AXUIElementRef element, BCDict identity, BCDict server, BOOL accessory,
                         BOOL hidden, BOOL *incomplete) {
    CFArrayRef values = NULL;
    AXError error = AXUIElementCopyMultipleAttributeValues(element, (__bridge CFArrayRef)attributes(), 0, &values);
    NSArray *v = CFBridgingRelease(values);
    if (error || v.count != attributes().count) {
        *incomplete = YES;
        return nil;
    }
    for (NSInteger i=0; i<6; ++i) {
        AXError status = 0;
        if (unpack(v[i], kAXValueAXErrorType, &status) && messagingError(status)) {
            *incomplete = YES;
            return nil;
        }
    }
    if (![BCString(v[0]) isEqualToString:@"AXWindow"]) return nil;
    NSString *subrole = BCString(v[1]);
    if (!subrole.length || [subrole isEqualToString:@"AXUnknown"] || [subrole isEqualToString:@"AXSheet"]) return nil;
    BOOL minimized = truth(v[2]), full = truth(v[3]);
    CGRect ax = CGRectZero;
    BOOL geometry = unpack(v[4], kAXValueCGPointType, &ax.origin) && unpack(v[5], kAXValueCGSizeType, &ax.size);
    CGRect cg = BCServerFrame(server);
    // Kept for inactive spaces, native fullscreen and minimization. AX can
    // retain the pre-Mission Control frame while CG returns a thumbnail.
    if (!geometry || CGRectIsEmpty(ax)) ax = cg;
    if (CGRectIsEmpty(ax) || !isfinite(ax.origin.x) || !isfinite(ax.origin.y) ||
        !isfinite(ax.size.width) || !isfinite(ax.size.height)) return nil;
    NSInteger layer = [server[(__bridge NSString *)kCGWindowLayer] integerValue];
    Boolean movable = false, resizable = false;
    if (!minimized && !full && !hidden) {
        error = AXUIElementIsAttributeSettable(element, CFSTR("AXPosition"), &movable);
        if (messagingError(error)) { *incomplete = YES; return nil; }
        if (error || !movable) return nil;
        error = AXUIElementIsAttributeSettable(element, CFSTR("AXSize"), &resizable);
        if (messagingError(error)) { *incomplete = YES; return nil; }
    }
    BOOL standard = [subrole isEqualToString:@"AXStandardWindow"];
    BOOL onScreen = truth(server[(__bridge NSString *)kCGWindowIsOnscreen]);
    BOOL inactive = !onScreen && !hidden && !minimized && !full;
    NSInteger fullscreen = button(v[6],accessory);
    NSInteger close = button(v[8],!standard || accessory || layer == 3);
    NSInteger zoom = button(v[7],!fullscreen && (close || BCElement(v[14])));
    BCDict traits = @{@"subrole":subrole, @"accessory":BCB(accessory), @"close":@(close), @"full":@(fullscreen),
                      @"zoom":@(zoom), @"mini":@(button(v[16],layer == 3)), @"identifier":BCString(v[12]),
                      @"cancel":BCB(BCElement(v[13])), @"default_button":BCB(BCElement(v[14])),
                      @"title_bar":BCB(BCElement(v[15]))};
    NSMutableDictionary *r = [@{@"id":identity, @"frame":BCFrame(ax), @"traits":traits,
                   @"resizable":BCB(resizable != 0), @"modal":BCB(truth(v[9])), @"hidden":BCB(hidden),
                   @"layer":@(layer), @"minimized":BCB(minimized), @"fullscreen":BCB(full), @"inactive":BCB(inactive)} mutableCopy];
    // Private fields stripped by the Blood model before any public output.
    for (NSUInteger i=10; i<=11; ++i) {
        NSString *s = BCString(v[i]);
        if (s.length && s.length <= 32768) r[i == 10 ? @"title" : @"document"] = s;
    }
    return r;
}

// Read the window list and its focus in a single message. Some AX
// providers support individual attributes only. Keep the same fallback
// and never turn a failed read into evidence that all windows closed.
static id appWindows(AXUIElementRef app, id *focused, AXError *error) {
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = @[@"AXWindows", @"AXFocusedWindow"]; });
    CFArrayRef values = NULL;
    *error = AXUIElementCopyMultipleAttributeValues(app, (__bridge CFArrayRef)keys, 0, &values);
    NSArray *results = CFBridgingRelease(values);
    if (!*error && results.count == 2) {
        if ([results[0] isKindOfClass:NSArray.class]) {
            if (BCElement(results[1])) *focused = results[1];
            return results[0];
        }
        AXError status = 0;
        if (unpack(results[0], kAXValueAXErrorType, &status) && messagingError(status)) {
            *error = status;
            return nil;
        }
    }
    if (messagingError(*error)) return nil;
    id windows = attr(app,@"AXWindows",error);
    if ([windows isKindOfClass:NSArray.class]) *focused = BCAttribute(app,@"AXFocusedWindow");
    return windows;
}

static BCDict readApp(NSRunningApplication *app, BCDict identifier, NSDictionary *server, NSNumber *frontPID, BOOL displayed) {
    @autoreleasepool {
        pid_t pid = app.processIdentifier;
        NSString *bundle = app.bundleIdentifier ?: @"unknown";
        AXUIElementRef ax = AXUIElementCreateApplication(pid);
        if (!ax) return @{@"id":identifier, @"bundle":bundle, @"status":@"unavailable"};
        AXUIElementSetMessagingTimeout(ax,kReadTimeout);
        AXError err = 0;
        id focusedElement = nil;
        id windows = appWindows(ax,&focusedElement,&err);
        BOOL incomplete = err && err != kAXErrorNoValue && err != kAXErrorAttributeUnsupported;
        BOOL accessory = app.activationPolicy == NSApplicationActivationPolicyAccessory;
        BOOL hidden = app.hidden;
        NSMutableArray *items = [NSMutableArray array];
        CGWindowID focused = 0;
        BOOL listed = NO;
        if (!incomplete && [windows isKindOfClass:NSArray.class]) {
            id f = focusedElement;
            if (BCElement(f)) focused = BCWindowNumber((__bridge AXUIElementRef)f);
            NSMutableSet *seen = [NSMutableSet set];
            NSArray *ordered = BCElement(f) ? [@[f] arrayByAddingObjectsFromArray:windows] : windows;
            for (id item in ordered) {
                if (!BCElement(item)) continue;
                AXUIElementRef w = (__bridge AXUIElementRef)item;
                CGWindowID n = BCWindowNumber(w);
                if (!n) {
                    NSString *role = BCString(BCAttribute(w,@"AXSubrole"));
                    if ([role isEqualToString:@"AXStandardWindow"]) { incomplete = YES; break; }
                    continue;
                }
                if ([seen containsObject:@(n)]) continue;
                [seen addObject:@(n)];
                BCDict info = server[@(n)];
                if (info && [info[(__bridge NSString *)kCGWindowOwnerPID] intValue] != pid) continue;
                if (truth(info[(__bridge NSString *)kCGWindowIsOnscreen])) listed = YES;
                NSInteger layer = [info[(__bridge NSString *)kCGWindowLayer] integerValue];
                if (layer && layer != 3 && layer != 8) continue;
                BCDict wid = @{@"app":identifier,@"window_id":@(n)};
                BCDict sample = readWindow(w,wid,info,accessory,hidden,&incomplete);
                if (sample) [items addObject:sample];
                if (incomplete) break;
            }
        }
        CGWindowID offscreenFocus = 0;
        if (focused && [frontPID intValue] == pid && !incomplete && server[@(focused)] &&
            !truth(server[@(focused)][(__bridge NSString *)kCGWindowIsOnscreen])) offscreenFocus = focused;
        if ([frontPID intValue] == pid && !focused && !incomplete) {
            id f = BCAttribute(ax,@"AXMainWindow");
            if (BCElement(f)) focused = BCWindowNumber((__bridge AXUIElementRef)f);
        }
        if (![identifier[@"launched_at"] unsignedLongLongValue] && items.count) incomplete = YES;
        if (focused && !truth(server[@(focused)][(__bridge NSString *)kCGWindowIsOnscreen])) focused = 0;
        CFRelease(ax);
        return @{@"id":identifier,@"bundle":bundle,@"status":incomplete ? @"unavailable" : @"complete",
                 @"windows":incomplete ? @[] : items,@"focused":@(focused),@"offscreen_focus":@(offscreenFocus),
                 @"listed":BCB(!hidden && displayed && (listed || incomplete || [windows isKindOfClass:NSArray.class]))};
    }
}

static BOOL excluded(NSRunningApplication *app) {
    if (app.processIdentifier <= 0 || app.processIdentifier == getpid() || app.terminated) return YES;
    NSString *key = app.bundleIdentifier;
    return [key isEqualToString:@"local.sylvan.bloodcirculation"] || [key isEqualToString:@"anomaly.spaceman"] ||
           [key isEqualToString:@"com.apple.loginwindow"] || [key isEqualToString:@"com.apple.dock"] ||
           [key isEqualToString:@"com.apple.WindowManager"];
}

// Ignore unrelated always-on-top panels. Mission Control owns an on-screen
// window covering a complete display, including menu bar and Dock.
static BOOL shieldsDisplay(BCDict info, NSInteger layer, NSArray *screens) {
    if ((layer != 18 && layer != 19) || !truth(info[(__bridge NSString *)kCGWindowIsOnscreen])) return NO;
    NSString *owner = info[(__bridge NSString *)kCGWindowOwnerName];
    if (![owner isEqual:@"WindowManager"] && !(layer == 18 && [owner isEqual:@"Dock"])) return NO;
    CGRect frame = CGRectInset(BCServerFrame(info),-1,-1);
    for (BCDict screen in (screens ?: BCScreens())) {
        if (CGRectContainsRect(frame,BCRect(screen[@"bounds"]))) return YES;
    }
    return NO;
}

NSString *BCTransition(void) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    if (!windows) return @"busy";
    __block BOOL blocked = NO;
    for (BCDict info in windows) {
        if (shieldsDisplay(info,[info[(__bridge NSString *)kCGWindowLayer] integerValue],nil)) {
            blocked = YES;
            break;
        }
    }
    BCMainSync(^{ blocked = BCSleeping || BCObserveSpace(blocked); });
    return blocked ? @"busy" : @"ready";
}

// Scope AX reads per application. Handles never enter the returned survey.
// A queued input cancels the remaining background work between applications.
NSString *BCSurvey(BOOL interactive, BOOL probe) {
    if (!AXIsProcessTrusted()) return BCError(@"Accessibility permission is required to inspect windows");
    if (!windowNumber()) return BCError(@"macOS window identity API unavailable");
    NSArray *screens = BCScreens();
    __block NSArray<NSRunningApplication *> *apps;
    __block NSRunningApplication *front;
    __block CGPoint pointer = CGPointZero;
    __block BOOL sleeping, overview = NO;
    BCMainSync(^{
        apps = NSWorkspace.sharedWorkspace.runningApplications;
        front = NSWorkspace.sharedWorkspace.frontmostApplication;
        pointer = BCPointer();
        sleeping = BCSleeping;
    });
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    if ([session[@"CGSSessionScreenIsLocked"] boolValue]) sleeping = YES;
    NSArray *list = probe ? CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID)) : BCServerList();
    if (!list || !screens.count) return BCError(@"Window server is unavailable");
    NSMutableDictionary *server = [NSMutableDictionary dictionaryWithCapacity:list.count];
    NSCountedSet *owners = [NSCountedSet set];
    NSMutableSet *visibleOwners = [NSMutableSet set];
    NSMutableArray *present = [NSMutableArray array], *order = [NSMutableArray array];
    for (BCDict info in list) {
        NSNumber *number = info[(__bridge NSString *)kCGWindowNumber];
        if (!number) continue;
        [present addObject:number];
        NSInteger layer = [info[(__bridge NSString *)kCGWindowLayer] integerValue];
        if (!probe && !overview && shieldsDisplay(info,layer,screens)) overview = YES;
        if (layer && layer != 3 && layer != 8) continue;
        NSNumber *owner = info[(__bridge NSString *)kCGWindowOwnerPID];
        if (owner) [owners addObject:owner];
        server[number] = info;
        if (truth(info[(__bridge NSString *)kCGWindowIsOnscreen])) {
            [order addObject:number];
            if (owner) [visibleOwners addObject:owner];
        }
    }
    if (!probe && BCPort.worker && !BCScene) {
        BCMainSync(^{ overview = BCObserveSpace(overview); });
    }
    NSMutableArray *samples = [NSMutableArray array], *eligible = [NSMutableArray array];
    NSMutableDictionary *response = [@{@"screens":screens, @"apps":samples, @"present":present, @"order":order,
                @"sleeping":BCB(sleeping), @"overview":BCB(overview), @"complete":BCB(!sleeping && !overview),
                @"mouse_down":BCB(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft))}
                                mutableCopy];
    for (NSUInteger i = 0; i < screens.count; ++i) {
        if (CGRectContainsPoint(BCRect(screens[i][@"bounds"]), pointer)) {
            response[@"pointer_display"] = @(i);
            break;
        }
    }
    BCDict foreground = BCAppIdentity(front);
    if (foreground) response[@"frontmost"] = foreground;
    if (sleeping || overview) return BCJSON(response);
    NSMutableSet *knownPIDs = [NSMutableSet set];
    for (NSRunningApplication *app in apps) [knownPIDs addObject:@(app.processIdentifier)];
    NSMutableArray *all = [apps mutableCopy];
    for (NSNumber *owner in [owners.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if ([knownPIDs containsObject:owner] || owner.intValue <= 0) continue;
        NSRunningApplication *extra = [NSRunningApplication runningApplicationWithProcessIdentifier:owner.intValue];
        if (extra) [all addObject:extra];
    }
    for (NSRunningApplication *app in all) {
        if (excluded(app)) continue;
        if (probe && (app.hidden || ![visibleOwners containsObject:@(app.processIdentifier)])) continue;
        if (app.activationPolicy != NSApplicationActivationPolicyRegular && ![owners containsObject:@(app.processIdentifier)])
            continue;
        BCDict key = BCAppIdentity(app);
        if (!key) continue;
        [eligible addObject:app];
        [samples addObject:@{@"id":key,@"bundle":app.bundleIdentifier ?: @"unknown",@"status":@"unavailable"}];
    }
    NSNumber *pid = @(front.processIdentifier);
    // Start the next read as soon as an AX server answers. Waiting for
    // batches in lockstep makes one slow app stall the entire next batch.
    // Store results in NSWorkspace order, independent of completion order.
    NSUInteger n = eligible.count;
    NSArray *input = [samples copy];
    // Start the most window-heavy applications first. AX capability
    // queries are per-window, and a large app can dominate the tail.
    NSMutableArray<NSNumber *> *queue = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger i = 0; i < n; ++i) [queue addObject:@(i)];
    [queue sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSUInteger x = [owners countForObject:input[a.unsignedIntegerValue][@"id"][@"pid"]];
        NSUInteger y = [owners countForObject:input[b.unsignedIntegerValue][@"id"][@"pid"]];
        return x == y ? [a compare:b] : x > y ? NSOrderedAscending : NSOrderedDescending;
    }];
    __block _Atomic NSUInteger next = 0;
    __block _Atomic bool interrupted = false;
    dispatch_apply(MIN(4,n),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t task) {
        (void)task;
        for (;;) {
            NSUInteger position = atomic_fetch_add_explicit(&next,1,memory_order_relaxed);
            if (position >= n) return;
            NSUInteger index = queue[position].unsignedIntegerValue;
            if (!interactive && BCPort.pending && BCPort.pending()) {
                atomic_store_explicit(&interrupted,true,memory_order_relaxed);
                return;
            }
            @autoreleasepool {
                BCDict sample = nil;
                @try { sample = readApp(eligible[index],input[index][@"id"],server,pid,
                                         [visibleOwners containsObject:input[index][@"id"][@"pid"]]); }
                @catch (NSException *exception) { (void)exception; }
                if (sample) @synchronized(samples) { samples[index] = sample; }
            }
        }
    });
    if (atomic_load_explicit(&interrupted,memory_order_relaxed)) response[@"complete"] = @NO;
    for (BCDict app in samples) {
        if ([app[@"id"] isEqual:foreground] && [app[@"focused"] unsignedIntValue]) {
            response[@"focused"] = @{@"app":foreground,@"window_id":app[@"focused"]};
            break;
        }
    }
    return BCJSON(response);
}

// Thread-local cache is keyed by complete process incarnation and checked on
// each write. A recycled PID or stale AX object cannot receive an old frame.
id BCFind(BCDict key) {
    BCDict identity = key[@"app"];
    if (!BCMatches(identity)) return nil;
    pid_t pid = [identity[@"pid"] intValue];
    CGWindowID wid = [key[@"window_id"] unsignedIntValue];
    if (!wid) return nil;
    NSMutableDictionary *dict = NSThread.currentThread.threadDictionary;
    NSMutableDictionary *cache = dict[@"bc.windows"];
    if (!cache) { cache = [NSMutableDictionary dictionary]; dict[@"bc.windows"] = cache; }
    id existing = cache[key];
    if (existing && BCWindowNumber((__bridge AXUIElementRef)existing) == wid) return existing;
    if (cache.count > 256) [cache removeAllObjects];
    AXUIElementRef ax = AXUIElementCreateApplication(pid);
    if (!ax) return nil;
    AXUIElementSetMessagingTimeout(ax,kWriteTimeout);
    id focused = nil;
    AXError err = 0;
    id windows = appWindows(ax,&focused,&err);
    CFRelease(ax);
    if (![windows isKindOfClass:NSArray.class]) return nil;
    // Panels such as a save sheet may be reachable by AXFocusedWindow
    // even when their owner omits them from AXWindows.
    if (BCElement(focused) && BCWindowNumber((__bridge AXUIElementRef)focused) == wid) {
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)focused,kWriteTimeout);
        cache[key] = focused;
        return focused;
    }
    for (id item in windows) {
        if (BCElement(item) && BCWindowNumber((__bridge AXUIElementRef)item) == wid) {
            AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)item,kWriteTimeout);
            cache[key] = item;
            return item;
        }
    }
    return nil;
}
