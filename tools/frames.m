// Exercise the real adapter against only our own invisible fixture windows.
// There is deliberately no path, PID or window-ID override. No activation,
// event tap, permission prompt, keyboard registration or control socket.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>
#import <libproc.h>

extern char *circulation_request(const char *operation, const char *data);
static int child(void) {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    static NSPanel *panel;
    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(60,90,360,256)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskResizable|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.movableByWindowBackground = YES;
    panel.hasShadow = NO;
    panel.hidesOnDeactivate = NO;
    panel.ignoresMouseEvents = YES;
    // Outside the eligible layers of either window manager.
    panel.level = NSStatusWindowLevel+1;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.collectionBehavior = NSWindowCollectionBehaviorIgnoresCycle|NSWindowCollectionBehaviorTransient;
    [panel orderBack:nil];
    panel.level = NSStatusWindowLevel+1;
    [panel displayIfNeeded];
    if (panel.windowNumber < 1 || panel.visible == NO || panel.opaque || panel.level < 20) return 1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        printf("%d\n",(int)panel.windowNumber); fflush(stdout);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{ [NSApp terminate:nil]; });
    [NSApp run];
    return 0;
}

static NSDictionary *bounds(CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    return @{@"x":@(round(x)),@"y":@(round(y)),@"width":@(round(width)),@"height":@(round(height))};
}
static NSArray *apply(NSArray *moves) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:moves options:0 error:NULL];
    NSString *data = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    char *reply = circulation_request("apply",data.UTF8String);
    if (!reply) return nil;
    NSData *output = [NSData dataWithBytes:reply length:strlen(reply)];
    free(reply);
    return [NSJSONSerialization JSONObjectWithData:output options:0 error:NULL];
}

static BOOL lastOrderedIn;
static NSDictionary *liveFrame(NSDictionary *key) {
    CGWindowID number = [key[@"window_id"] unsignedIntValue];
    NSArray *wins = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll,kCGNullWindowID));
    NSDictionary *win = nil;
    for (NSDictionary *item in wins) if ([item[(__bridge NSString *)kCGWindowNumber] unsignedIntValue] == number) { win = item; break; }
    if (win && [win[(__bridge NSString *)kCGWindowLayer] integerValue] < 20)
        fprintf(stderr,"unexpected level %ld\n",(long)[win[(__bridge NSString *)kCGWindowLayer] integerValue]);
    if (!win) fprintf(stderr,"no record for fixture number %u\n",number);
    if (![win[(__bridge NSString *)kCGWindowOwnerPID] isEqual:key[@"app"][@"pid"]] ||
        [win[(__bridge NSString *)kCGWindowLayer] integerValue] < 20) return nil;
    lastOrderedIn = [win[(__bridge NSString *)kCGWindowIsOnscreen] boolValue];
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)win[(__bridge NSString *)kCGWindowBounds],&r)) return nil;
    return bounds(r.origin.x,r.origin.y,r.size.width,r.size.height);
}

static double applyTime;
// One of our test apps starts with enhanced UI enabled. An animated write
// leaves an intermediate frame on screen and a leaked override changes the
// attribute. Check both, including the app which must remain disabled.
static BOOL enhanced(NSDictionary *key, BOOL on, BOOL set) {
    AXUIElementRef app = AXUIElementCreateApplication([key[@"app"][@"pid"] intValue]);
    if (!app) return NO;
    CFBooleanRef expected = on ? kCFBooleanTrue : kCFBooleanFalse;
    CFStringRef name = CFSTR("AXEnhancedUserInterface");
    if (set) AXUIElementSetAttributeValue(app,name,expected);
    CFTypeRef actual = NULL;
    AXError error = AXUIElementCopyAttributeValue(app,name,&actual);
    BOOL matches = !error && actual && CFEqual(actual,expected);
    if (actual) CFRelease(actual);
    CFRelease(app);
    if (!matches) fprintf(stderr,"Enhanced UI expected %d, read error %d\n",on,error);
    return matches;
}

static BOOL batch(NSArray *ids, NSArray *frames, NSString *operation) {
    NSMutableArray *moves = [NSMutableArray array];
    for (NSUInteger i=0;i<ids.count;++i) {
        if (!liveFrame(ids[i])) return NO;
        [moves addObject:@{@"id":ids[i],@"frame":frames[i],@"operation":operation,@"resize":@YES}];
    }
    double t = NSProcessInfo.processInfo.systemUptime;
    NSArray *receipts = apply(moves);
    applyTime = (NSProcessInfo.processInfo.systemUptime-t)*1000;
    if (receipts.count != moves.count) return NO;
    for (NSUInteger i=0;i<ids.count;++i) {
        NSDictionary *actual = liveFrame(ids[i]);
        if (!enhanced(ids[i],i == 0,NO)) return NO;
        if (![receipts[i][@"verified"] boolValue] || ![receipts[i][@"id"] isEqual:ids[i]] ||
            ![receipts[i][@"frame"] isEqual:actual] || ![actual isEqual:frames[i]]) {
            fprintf(stderr,"%s expected %s, got %s\n",operation.UTF8String,
                [frames[i] description].UTF8String,actual.description.UTF8String);
            return NO;
        }
    }
    return YES;
}

static int test(NSMutableArray<NSTask *> *tasks) {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSMutableArray *ids = [NSMutableArray array], *originals = [NSMutableArray array];
    for (int i=0;i<2;++i) {
        NSTask *task = [NSTask new];
        task.executableURL = NSBundle.mainBundle.executableURL;
        task.arguments = @[@"--child"];
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        if (![task launchAndReturnError:NULL]) return 2;
        [tasks addObject:task];
        NSString *line = [[NSString alloc] initWithData:pipe.fileHandleForReading.availableData encoding:NSUTF8StringEncoding];
        if (line.intValue <= 0) return 3;
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:task.processIdentifier];
        for (int j=0;j<10 && !app;++j) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.025]];
            app = [NSRunningApplication runningApplicationWithProcessIdentifier:task.processIdentifier];
        }
        if (!app || app.terminated) return 4;
        long long stamp = llround(app.launchDate.timeIntervalSince1970*1000);
        if (!stamp) {
            struct proc_bsdinfo info = {0};
            if (proc_pidinfo(task.processIdentifier,PROC_PIDTBSDINFO,0,&info,sizeof info) != sizeof info) return 4;
            stamp = info.pbi_start_tvsec*1000+info.pbi_start_tvusec/1000;
        }
        NSDictionary *identity = @{@"pid":@(task.processIdentifier),@"launched_at":@(stamp)};
        NSDictionary *key = @{@"app":identity,@"window_id":@(line.intValue)};
        NSDictionary *original = liveFrame(key);
        if (!original) return 5;
        if (!enhanced(key,i == 0,YES)) return 11;
        [originals addObject:original];
        [ids addObject:key];
    }
    NSScreen *main = NSScreen.screens.firstObject;
    NSRect r = main.visibleFrame;
    CGFloat x = NSMinX(r)+16, y = NSMaxY(main.frame)-NSMaxY(r)+16;
    NSArray *start = @[bounds(x,y,430,302),bounds(x+50,y+24,500,365)];
    NSArray *end = @[bounds(x+14,y+10,496,426),bounds(x+100,y+51,520,375)];
    if (!batch(ids,start,@"place")) return 6;
    NSMutableArray *times = [NSMutableArray array], *placements = [NSMutableArray array];
    for (int i=0;i<30;++i) {
        double t = NSProcessInfo.processInfo.systemUptime;
        if (!batch(ids,i % 2 ? start : end,@"place")) return 7;
        [placements addObject:@(applyTime)];
        [times addObject:@((NSProcessInfo.processInfo.systemUptime-t)*1000)];
    }
    if (NSScreen.screens.count > 1) {
        NSRect other = NSScreen.screens[1].visibleFrame;
        CGFloat left = NSMinX(other)+24, top = NSMaxY(main.frame)-NSMaxY(other)+24;
        if (NSWidth(other) >= 640 && NSHeight(other) >= 480) {
            NSArray *across = @[bounds(left,top,550,430),bounds(left+20,top+20,536,360)];
            for (int i=0;i<5;++i) {
                if (!batch(ids,across,@"place") || !batch(ids,start,@"place")) return 12;
            }
            puts("PASS 5 round trips across real displays with transparent fixtures");
        }
    }
    CGFloat far = 0;
    for (NSScreen *s in NSScreen.screens) far = MAX(far,NSMaxX(s.frame));
    if (!batch(ids,@[bounds(far-1,y,430,302),bounds(far-1,y+24,500,365)],@"park")) return 8;
    printf("WindowServer marks the parked fixture %s\n",lastOrderedIn ? "on-screen" : "off-screen");
    if (!batch(ids,end,@"reveal") || !batch(ids,originals,@"restore")) return 9;
    // Recycled PID guard, using the same fixture with an invalid launch date.
    NSMutableDictionary *wrong = [ids.firstObject mutableCopy];
    wrong[@"app"] = @{@"pid":wrong[@"app"][@"pid"],@"launched_at":@1};
    apply(@[@{@"id":wrong,@"frame":start[0],@"operation":@"place",@"resize":@YES}]);
    if (![liveFrame(ids.firstObject) isEqual:originals.firstObject]) return 10;
    [placements sortUsingSelector:@selector(compare:)];
    printf("Window adapter p50 %.2f ms, p95 %.2f ms\n",[placements[15] doubleValue],[placements[28] doubleValue]);
    [times sortUsingSelector:@selector(compare:)];
    printf("PASS 2 transparent fixture apps, 30 immediate batches, enhanced UI restoration, park, reveal, restore and stale identity guard. Batch p50 %.2f ms, p95 %.2f ms including independent checks\n",
        [times[15] doubleValue],[times[28] doubleValue]);
    return 0;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1],"--child")) return child();
        if (argc != 1) return 1;
        if (!AXIsProcessTrusted()) { fprintf(stderr,"SKIP Accessibility is unavailable. No changes made.\n"); return 77; }
        NSMutableArray<NSTask *> *tasks = [NSMutableArray array];
        int rc = 0;
        @try { rc = test(tasks); }
        @finally {
            for (NSTask *task in tasks) { if (task.running) [task terminate]; [task waitUntilExit]; }
        }
        if (rc) fprintf(stderr,"Frame test exited at stage %d\n",rc);
        return rc;
    }
}
