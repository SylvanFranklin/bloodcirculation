// The main thread runs AppKit. A joinable worker owns Blood's manager and
// the control socket. Neither side can retain objects in the other's heap.
#import "Interface.h"
#import <pthread.h>

static BCDict scene;
static BOOL running, terminating;
static int exitCode;
static pthread_t worker;
static NSString *pendingURL;

static void stopApplication(void) {
    [NSApp stop:nil];
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    [NSApp postEvent:wake atStart:NO];
}
static void *controller(void *context) {
    (void)context;
    @autoreleasepool {
        pthread_setname_np("bloodcirculation worker");
        int result = BCPort.worker();
        dispatch_async(dispatch_get_main_queue(),^{
            exitCode = result;
            running = NO;
            BCClosePanels();
            if (terminating) [NSApp replyToApplicationShouldTerminate:YES];
            else stopApplication();
        });
    }
    return NULL;
}

// Main-thread only. A fresh WindowServer probe can clear an old shield.
// The short grace also protects the exit zoom and cross-Space slide.
static NSTimeInterval spaceUntil;
BOOL BCObserveSpace(BOOL shield) {
    NSTimeInterval t = NSProcessInfo.processInfo.systemUptime;
    if (shield) spaceUntil = MAX(spaceUntil, t + .35);
    BOOL held = t < spaceUntil;
    if (held != BCOverview) {
        BCOverview = held;
        if (held) { BCCancelPointer(); BCClosePanels(); }
        else BCUpdatePanels();
    }
    return held;
}

static void systemEvents(void) {
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    for (NSString *name in @[NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification,
            NSWorkspaceDidHideApplicationNotification, NSWorkspaceDidUnhideApplicationNotification,
            NSWorkspaceDidActivateApplicationNotification, NSWorkspaceActiveSpaceDidChangeNotification]) {
        [workspace addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *n){
            if ([n.name isEqual:NSWorkspaceDidLaunchApplicationNotification] ||
                [n.name isEqual:NSWorkspaceDidTerminateApplicationNotification]) BCObserveRefresh();
            if ([n.name isEqual:NSWorkspaceActiveSpaceDidChangeNotification]) {
                spaceUntil = NSProcessInfo.processInfo.systemUptime + .70;
                BCObserveSpace(NO);
                BCPost(BC_SYSTEM,@"space");
            }
            if ([n.name isEqual:NSWorkspaceDidActivateApplicationNotification]) BCRecentApplication(n.userInfo[NSWorkspaceApplicationKey]);
            BCWake();
        }];
    }
    for (NSString *name in @[NSWorkspaceWillSleepNotification,NSWorkspaceScreensDidSleepNotification,
                             NSWorkspaceSessionDidResignActiveNotification]) {
        [workspace addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *n){
            (void)n;
            BCSleeping = YES; BCCancelPointer(); BCClosePanels(); BCWake();
        }];
    }
    for (NSString *name in @[NSWorkspaceDidWakeNotification,NSWorkspaceScreensDidWakeNotification,
                             NSWorkspaceSessionDidBecomeActiveNotification]) {
        [workspace addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *n){
            (void)n;
            BCSleeping = NO; BCPost(BC_SYSTEM,@"wake");
        }];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
        object:nil queue:main usingBlock:^(NSNotification *n){
            (void)n;
            BCClosePanels(); BCPost(BC_SYSTEM,@"display");
        }];
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged
        object:nil queue:main usingBlock:^(NSNotification *n){ (void)n; BCPost(BC_SYSTEM,@"keymap"); }];
}

static void makeMenu(void) {
    NSMenu *main = [NSMenu new];
    NSMenu *app = [NSMenu new];
    NSMenuItem *brand = BCItem(main,@"bloodcirculation",nil,nil);
    brand.submenu = app;
    BCItem(app,@"Settings…",@",",^{ BCShowSettings(@"general",nil); });
    BCItem(app,@"Playground…",@"D",^{ BCShowSettings(@"playground",nil); }).keyEquivalentModifierMask =
        NSEventModifierFlagShift|NSEventModifierFlagCommand;
    [app addItem:NSMenuItem.separatorItem];
    BCItem(app,@"Close Window",@"w",^{ [NSApp.keyWindow performClose:nil]; });
    BCItem(app,@"Quit bloodcirculation",@"q",^{ [NSApp terminate:nil]; });
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    BCItem(main,@"Edit",nil,nil).submenu = edit;
    [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = main;
}

@interface BCApplication : NSObject <NSApplicationDelegate>
@property BOOL launched;
@end
@implementation BCApplication
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    if (!scene[@"simulation"]) makeMenu();
    if (scene[@"state"]) {
        BCState = scene[@"state"];
        BCShowSample(scene[@"pane"]);
        return;
    }
    if (!BCScene) systemEvents();
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr,16*1024*1024);
    int result = pthread_create(&worker,&attr,controller,NULL);
    pthread_attr_destroy(&attr);
    if (result) { exitCode = 1; stopApplication(); return; }
    self.launched = YES;
    running = YES;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    if (!running) return NSTerminateNow;
    terminating = YES;
    BCPort.post(BC_SYSTEM,"quit");
    // Keep AppKit responsive while the worker restores parked windows.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,17*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (running && terminating) [NSApp replyToApplicationShouldTerminate:YES];
    });
    return NSTerminateLater;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender; return BCScene && scene[@"state"];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    if (BCState) BCShowSettings(@"general",nil);
    return NO;
}
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    if (BCScene) return;
    for (NSURL *url in urls) {
        if (![url.scheme.lowercaseString isEqual:@"bloodcirculation"] || url.absoluteString.length > 2048) continue;
        NSString *request = [@"open " stringByAppendingString:url.absoluteString];
        if (BCState) BCCommand(request);
        else pendingURL = request;
    }
}
@end

static void present(BCDict state) {
    if (!state || BCScene) return;
    BOOL first = !BCState;
    BCState = state;
    BCSetConfigWatch(state[@"config_path"]);
    BCApplyInputState(state);
    BCUpdateStatus();
    BCUpdatePanels();
    BCUpdateSwitcher();
    BCRefreshSettings();
    if ([state[@"show_hud"] boolValue] && [state[@"prefs"][@"hud"] boolValue]) BCShowHUD();
    if (first && pendingURL) { BCCommand(pendingURL); pendingURL = nil; }
    else if (first && [state[@"setup"][@"welcome"] boolValue]) BCShowSettings(@"setup",nil);
}

NSString *BCUIRequest(NSString *op, NSString *body) {
    if ([op isEqual:@"simulation"]) return BCString(scene[@"simulation"]);
    if ([op isEqual:@"check-for-updates"]) {
        dispatch_async(dispatch_get_main_queue(),^{ BCNotify(@"This local build has no configured release feed."); });
        return @"source-build";
    }
    if ([op isEqual:@"state"]) {
        BCDict state = BCParse(body);
        dispatch_async(dispatch_get_main_queue(),^{ present(state); });
    } else if ([op isEqual:@"open"]) {
        BCDict dest = BCParse(body);
        dispatch_async(dispatch_get_main_queue(),^{
            BCShowSettings(dest[@"pane"],dest[@"highlight"]);
            if ([dest[@"unknown"] boolValue]) BCNotify(@"That settings page isn’t available.");
        });
    } else if ([op isEqual:@"preview"] || [op isEqual:@"scrub"]) {
        BCDict note = BCParse(body);
        dispatch_async(dispatch_get_main_queue(),^{
            if ([op isEqual:@"scrub"]) BCScrub(note);
            else BCPreview([note isKindOfClass:NSDictionary.class] ? note : nil);
        });
    } else if ([op isEqual:@"failure"] || [op isEqual:@"notice"]) {
        if (!BCScene) dispatch_async(dispatch_get_main_queue(),^{ BCNotify(body); });
    } else return nil;
    return @"";
}

__attribute__((visibility("default")))
int circulation_main(const BCCallbacks *callbacks, const char *description) {
    @autoreleasepool {
        if (!callbacks || !callbacks->post || !callbacks->worker || !NSThread.isMainThread) return 1;
        BCPort = *callbacks;
        BCScene = description && description[0];
        if (BCScene) {
            scene = BCParse([NSString stringWithUTF8String:description]);
            if (!scene[@"state"] && !BCString(scene[@"simulation"]).length) return 1;
        }
        NSApplication *app = NSApplication.sharedApplication;
        NSString *output = BCString(scene[@"output"]);
        BOOL headless = scene[@"simulation"] || output.length;
        [app setActivationPolicy:headless ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyAccessory];
        if (output.length) {
            BCState = scene[@"state"];
            return BCWriteScene(scene[@"pane"],output) ? 0 : 1;
        }
        BCApplication *delegate = [BCApplication new];
        app.delegate = delegate;
        [app run];
        if (delegate.launched) pthread_join(worker,NULL);
        app.delegate = nil;
        return exitCode;
    }
}
