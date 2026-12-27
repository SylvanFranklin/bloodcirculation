// AX writes are separated into per-app batches. Confirm against WindowServer,
// since many clients acknowledge AX writes before moving their real window.
#import "Circulation.h"
#import <dlfcn.h>
#import <unistd.h>

static BOOL setValue(AXUIElementRef el, CFStringRef name, AXValueType type, const void *data) {
    AXValueRef value = AXValueCreate(type, data);
    if (!value) return NO;
    AXError err = AXUIElementSetAttributeValue(el, name, value);
    CFRelease(value);
    return err == kAXErrorSuccess;
}

// With enhanced UI enabled, some clients animate each AXSize and AXPosition
// write separately. Scope the change to the actual writes. Never change the
// system motion preference or enable an attribute that was off on entry.
static id suppressMotion(pid_t pid) {
    id object = CFBridgingRelease(AXUIElementCreateApplication(pid));
    if (!object) return nil;
    AXUIElementRef app = (__bridge AXUIElementRef)object;
    AXUIElementSetMessagingTimeout(app,.12);
    if (![BCAttribute(app,@"AXEnhancedUserInterface") isEqual:@YES]) return nil;
    // AppKit may return kAXErrorNotImplemented even when the write took
    // effect. The original value alone determines whether to restore.
    AXUIElementSetAttributeValue(app,CFSTR("AXEnhancedUserInterface"),kCFBooleanFalse);
    return object;
}

static void moveBatch(NSArray *motions) {
    @autoreleasepool {
        NSMutableSet *seen = [NSMutableSet set];
        NSMutableArray *restore = [NSMutableArray array];
        @try {
            for (BCDict motion in motions) {
                CGRect r = BCRect(motion[@"frame"]);
                if (CGRectIsEmpty(r)) continue;
                id obj = BCFind(motion[@"id"]); // Verify launch time and window ID before touching the app.
                if (!obj) continue;
                BCDict owner = motion[@"id"][@"app"];
                if (![seen containsObject:owner]) {
                    [seen addObject:owner];
                    id app = suppressMotion([owner[@"pid"] intValue]);
                    if (app) [restore addObject:app];
                }
                AXUIElementRef win = (__bridge AXUIElementRef)obj;
                BOOL resize = [motion[@"resize"] boolValue];
                if (resize) setValue(win, CFSTR("AXSize"), kAXValueCGSizeType, &r.size);
                setValue(win, CFSTR("AXPosition"), kAXValueCGPointType, &r.origin);
                // Cross-display moves frequently acquire a new size constraint.
                if (resize) setValue(win, CFSTR("AXSize"), kAXValueCGSizeType, &r.size);
            }
        } @finally {
            for (id object in restore) {
                AXUIElementRef app = (__bridge AXUIElementRef)object;
                if (AXUIElementSetAttributeValue(app,CFSTR("AXEnhancedUserInterface"),kCFBooleanTrue) == kAXErrorCannotComplete)
                    AXUIElementSetAttributeValue(app,CFSTR("AXEnhancedUserInterface"),kCFBooleanTrue);
            }
        }
    }
}

static BOOL reached(BCDict motion, CGRect observed, NSArray *screens) {
    CGRect target = BCRect(motion[@"frame"]);
    if ([motion[@"operation"] isEqualToString:@"park"]) {
        for (BCDict s in screens) {
            CGRect overlap = CGRectIntersection(observed,BCRect(s[@"bounds"]));
            if (!CGRectIsNull(overlap) && overlap.size.height > 0 &&
                (overlap.size.width > 1 || (overlap.size.width > 0 && observed.size.width <= 1))) return NO;
        }
        return YES;
    }
    return fabs(observed.origin.x - target.origin.x) <= 2 &&
           fabs(observed.origin.y - target.origin.y) <= 2;
}

static NSArray *verify(NSArray *motions) {
    NSArray *screens = nil;
    NSMutableArray *numbers = [NSMutableArray arrayWithCapacity:motions.count];
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:motions.count];
    BOOL needsArrival = NO;
    for (BCDict motion in motions) {
        [results addObject:@{@"id":motion[@"id"],@"verified":@NO}];
        [numbers addObject:motion[@"id"][@"window_id"]];
        NSString *operation = motion[@"operation"];
        if (!screens && [operation isEqual:@"park"]) screens = BCScreens();
        if ([operation isEqualToString:@"reveal"] || [operation isEqualToString:@"restore"]) needsArrival = YES;
    }
    CFTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + (needsArrival ? .24 : .035);
    unsigned attempts = 0;
    while (YES) {
        @autoreleasepool {
            NSMutableDictionary *frames = [NSMutableDictionary dictionary];
            for (BCDict info in BCServerItems(numbers)) {
                NSNumber *number = info[(__bridge NSString *)kCGWindowNumber];
                if (number) frames[number] = info;
            }
            BOOL waiting = NO;
            for (NSUInteger i=0; i<motions.count; ++i) {
                BCDict motion = motions[i], key = motion[@"id"];
                BCDict info = frames[key[@"window_id"]];
                CGRect actual = BCServerFrame(info);
                if (!info || CGRectIsEmpty(actual) || ![info[(__bridge NSString *)kCGWindowOwnerPID] isEqual:key[@"app"][@"pid"]]) {
                    results[i] = @{@"id":key,@"verified":@NO};
                    waiting = YES;
                    continue;
                }
                results[i] = @{@"id":key,@"verified":@YES,@"frame":BCFrame(actual)};
                if (!reached(motion,actual,screens)) waiting = YES;
            }
            if (!waiting || NSProcessInfo.processInfo.systemUptime >= deadline) break;
            // AppKit can publish new bounds one display transaction later.
            // Probe quickly at first, then back off for a genuinely slow app.
            usleep(attempts < 3 ? 1100 : (attempts < 6 ? 2800 : 6500));
            ++attempts;
        }
    }
    return results;
}

NSString *BCApply(NSArray *motions) {
    if (!AXIsProcessTrusted() || BCScene) return BCError(@"Accessibility unavailable");
    if (!motions.count) return @"[]";
    NSMutableDictionary *groups = [NSMutableDictionary dictionary];
    BOOL parking = NO;
    for (BCDict motion in motions) {
        NSNumber *key = motion[@"id"][@"app"][@"pid"];
        if (!groups[key]) groups[key] = [NSMutableArray array];
        [groups[key] addObject:motion];
        if ([motion[@"operation"] isEqual:@"park"]) parking = YES;
    }
    if (parking || groups.count < 2) {
        // Departure is ordered back-to-front (including overlapping apps).
        moveBatch(motions);
    } else {
        NSArray *batches = groups.allValues;
        dispatch_apply(batches.count,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t index) {
            @try { moveBatch(batches[index]); }
            @catch (NSException *exception) { (void)exception; }
        });
    }
    return BCJSON(verify(motions));
}

// Private single-window activation is optional. Resolve all symbols before
// fronting the process, validate the target incarnation first, and fall back
// to public AX activation whenever the OS or ABI is not supported.
static BOOL frontOne(pid_t pid, CGWindowID wid) {
    typedef struct { uint32_t hi,lo; } Serial;
    typedef int32_t (*Get)(pid_t,Serial *);
    typedef int32_t (*Front)(const Serial *,uint32_t,unsigned long);
    typedef int32_t (*Post)(const Serial *,uint8_t *);
    static Get get;
    static Front front;
    static Post post;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSInteger major = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
        if (major < 14 || major > 27) return;
        void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LOCAL|RTLD_LAZY);
        get = (Get)dlsym(RTLD_DEFAULT,"GetProcessForPID");
        if (sky) {
            front = (Front)dlsym(sky,"_SLPSSetFrontProcessWithOptions");
            post = (Post)dlsym(sky,"SLPSPostEventRecordTo");
        }
    });
    Serial serial = {0};
    if (!get || !front || !post || !wid || pid <= 0 || get(pid, &serial) ||
        (!serial.hi && !serial.lo) || front(&serial, wid, 0x200)) return NO;
    // Paired key-window notifications use coordinates outside all content.
    for (uint32_t kind = 1; kind <= 2; ++kind) {
        _Alignas(8) uint8_t event[256] = {0};
        const uint32_t length = 248;
        const CGPoint outside = {300000,300000};
        memcpy(event + 4, &length, 4);
        memcpy(event + 8, &kind, 4);
        memcpy(event + 16, &outside, sizeof outside);
        memcpy(event + 32, &outside, sizeof outside);
        event[58] = 16;
        memcpy(event + 60, &wid, sizeof wid);
        if (post(&serial,event)) return NO;
    }
    return YES;
}

NSString *BCFocus(BCDict request) {
    if (BCScene || !AXIsProcessTrusted()) return BCError(@"Accessibility unavailable");
    BCDict key = request[@"id"];
    if ([request[@"raise"] boolValue] && [key isKindOfClass:NSDictionary.class]) {
        id obj = BCFind(key);
        if (!obj) return BCError(@"Window no longer available");
        AXUIElementRef window = (__bridge AXUIElementRef)obj;
        pid_t pid = [key[@"app"][@"pid"] intValue];
        CGWindowID number = [key[@"window_id"] unsignedIntValue];
        if (!frontOne(pid,number)) {
            AXUIElementRef app = AXUIElementCreateApplication(pid);
            if (app) {
                AXUIElementSetMessagingTimeout(app,.12);
                AXUIElementSetAttributeValue(app,CFSTR("AXFrontmost"),kCFBooleanTrue);
                AXUIElementSetAttributeValue(app,CFSTR("AXFocusedWindow"),window);
                CFRelease(app);
            }
            AXUIElementSetAttributeValue(window,CFSTR("AXMain"),kCFBooleanTrue);
        }
        AXUIElementPerformAction(window,kAXRaiseAction);
        AXUIElementSetAttributeValue(window,kAXFocusedAttribute,kCFBooleanTrue);
    }
    NSString *warp = request[@"warp"];
    if (![warp isEqual:@"off"] && !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft)) {
        CGEventRef event = CGEventCreate(NULL);
        if (event) {
            CGPoint pointer = CGEventGetLocation(event);
            CFRelease(event);
            CGRect rect = BCRect(request[@"frame"]);
            CGRect limit = [warp isEqual:@"display"] ? BCRect(request[@"display"]) : rect;
            if (!CGRectIsEmpty(rect) && !CGRectContainsPoint(limit,pointer))
                CGWarpMouseCursorPosition(CGPointMake(CGRectGetMidX(rect),CGRectGetMidY(rect)));
        }
    }
    return @"";
}

static NSArray *children(id obj) {
    if (!BCElement(obj)) return @[];
    id value = BCAttribute((__bridge AXUIElementRef)obj,@"AXChildren");
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

static NSSet *tabTitles(void) {
    static NSMutableSet *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSMutableSet setWithArray:@[@"move tab to new window", @"move tabs to new window", @"move tab(s) to new window"]];
        NSString *path = @"/System/Library/Frameworks/AppKit.framework/Resources/MenuCommands.loctable";
        NSDictionary *table = [NSDictionary dictionaryWithContentsOfFile:path];
        for (id locale in table.allValues) {
            if (![locale isKindOfClass:NSDictionary.class]) continue;
            NSString *s = BCString(locale[@"Move Tab to New Window"]);
            if (s.length) [names addObject:s.lowercaseString];
        }
    });
    return names;
}

NSString *BCDetach(BCDict key) {
    if (BCScene || !AXIsProcessTrusted() || !BCMatches(key[@"app"])) return BCError(@"Invalid focused application");
    pid_t pid = [key[@"app"][@"pid"] intValue];
    if (pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) return BCError(@"Focus changed");
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementRef ax = (__bridge AXUIElementRef)app;
    AXUIElementSetMessagingTimeout(ax,.12);
    id focus = BCAttribute(ax,@"AXFocusedWindow");
    if (!BCElement(focus) || BCWindowNumber((__bridge AXUIElementRef)focus) != [key[@"window_id"] unsignedIntValue])
        return BCError(@"Focus changed");
    NSArray *menus = children(BCAttribute(ax,@"AXMenuBar"));
    for (NSInteger i = menus.count - 1; i >= MAX(0,(NSInteger)menus.count - 4); --i) {
        for (id menu in children(menus[i])) {
            for (id action in children(menu)) {
                if (!BCElement(action)) continue;
                AXUIElementRef item = (__bridge AXUIElementRef)action;
                NSString *name = BCString(BCAttribute(item,@"AXIdentifier"));
                if (![name isEqual:@"moveTabToNewWindow:"]) {
                    NSString *title = [BCString(BCAttribute(item,@"AXTitle")) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                    if (![tabTitles() containsObject:title.lowercaseString]) continue;
                }
                if (![BCAttribute(item,@"AXEnabled") boolValue]) return @"single";
                if (pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) return BCError(@"Focus changed");
                return AXUIElementPerformAction(item,kAXPressAction) ? BCError(@"Could not detach tab") : @"detached";
            }
        }
    }
    return @"single";
}

// Read just the front window's identity. A shortcut can overtake the AX
// notification for a click on the other monitor, even within the same app.
static NSString *currentFocus(void) {
    if (BCScene || !AXIsProcessTrusted()) return @"";
    __block NSRunningApplication *front;
    BCMainSync(^{ front = NSWorkspace.sharedWorkspace.frontmostApplication; });
    BCDict owner = BCAppIdentity(front);
    if (!owner || front.terminated) return @"";
    AXUIElementRef app = AXUIElementCreateApplication(front.processIdentifier);
    if (!app) return @"";
    AXUIElementSetMessagingTimeout(app,.06);
    id element = BCAttribute(app,@"AXFocusedWindow");
    CFRelease(app);
    if (!BCElement(element)) return @"";
    CGWindowID number = BCWindowNumber((__bridge AXUIElementRef)element);
    return number ? BCJSON(@{@"app":owner,@"window_id":@(number)}) : @"";
}

NSString *BCWindowRequest(NSString *op, NSString *body) {
    if ([op isEqual:@"transition"]) return BCTransition();
    if ([op isEqual:@"current-focus"]) return currentFocus();
    if ([op isEqual:@"survey"]) return BCSurvey(![body isEqual:@"background"], [body isEqual:@"probe"]);
    if ([op isEqual:@"apply"]) return BCApply(BCParse(body));
    if ([op isEqual:@"focus"]) return BCFocus(BCParse(body));
    if ([op isEqual:@"detach"]) return BCDetach(BCParse(body));
    return nil;
}
