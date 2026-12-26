#import "Circulation.h"
#import <fcntl.h>
#import <unistd.h>

// The AXObserver instances, notification tokens and run loop sources all
// live and die on this thread. The callback never inspects a window.
static void observed(AXObserverRef observer, AXUIElementRef element, CFStringRef name, void *context) {
    (void)observer; (void)element; (void)name; (void)context;
    BCWake();
}

@interface BCObserverHub : NSObject
@property(atomic,copy) NSDictionary<NSNumber *,NSNumber *> *processes;
@property(atomic) BOOL stopping;
@property(atomic,strong) NSThread *thread;
@end

@implementation BCObserverHub
- (void)update {
    NSMutableDictionary *apps = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.processIdentifier <= 0 || app.processIdentifier == getpid() || app.terminated ||
            app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
        BCDict key = BCAppIdentity(app);
        if (key) apps[key[@"pid"]] = key[@"launched_at"];
    }
    self.processes = apps;
}

- (void)run {
    @autoreleasepool {
        NSMutableDictionary *observers = [NSMutableDictionary dictionary];
        NSDictionary *last = @{};
        CFRunLoopRef loop = CFRunLoopGetCurrent();
        NSArray *names = @[@"AXWindowCreated", @"AXUIElementDestroyed", @"AXWindowMoved", @"AXWindowResized",
                           @"AXFocusedWindowChanged", @"AXMainWindowChanged", @"AXWindowMiniaturized",
                           @"AXWindowDeminiaturized", @"AXApplicationHidden", @"AXApplicationShown",
                           @"AXFocusedUIElementChanged", @"AXTitleChanged"];
        while (!self.stopping) {
            @autoreleasepool {
                NSDictionary *current = self.processes;
                if (last != current) {
                    for (NSNumber *pid in observers.allKeys) {
                        if ([last[pid] isEqual:current[pid]]) continue;
                        AXObserverRef obs = (__bridge AXObserverRef)observers[pid];
                        CFRunLoopRemoveSource(loop,AXObserverGetRunLoopSource(obs),kCFRunLoopDefaultMode);
                        [observers removeObjectForKey:pid];
                    }
                    for (NSNumber *pid in current) {
                        if (self.stopping) break;
                        if (observers[pid]) continue;
                        AXObserverRef obs = NULL;
                        if (AXObserverCreate(pid.intValue,observed,&obs) || !obs) continue;
                        AXUIElementRef root = AXUIElementCreateApplication(pid.intValue);
                        if (root) {
                            AXUIElementSetMessagingTimeout(root,.10);
                            for (NSString *name in names) {
                                AXError err = AXObserverAddNotification(obs,root,(__bridge CFStringRef)name,NULL);
                                if (err == kAXErrorCannotComplete || err == kAXErrorAPIDisabled || self.stopping) break;
                            }
                            CFRelease(root);
                        }
                        CFRunLoopAddSource(loop,AXObserverGetRunLoopSource(obs),kCFRunLoopDefaultMode);
                        observers[pid] = CFBridgingRelease(obs);
                    }
                    last = current;
                }
                if (observers.count) CFRunLoopRunInMode(kCFRunLoopDefaultMode,.4,false);
                else [NSThread sleepForTimeInterval:.4];
            }
        }
        for (id value in observers.allValues) {
            AXObserverRef obs = (__bridge AXObserverRef)value;
            CFRunLoopRemoveSource(loop,AXObserverGetRunLoopSource(obs),kCFRunLoopDefaultMode);
        }
        [observers removeAllObjects];
        self.thread = nil;
    }
}
@end

static BCObserverHub *hub;
void BCObserveStart(void) {
    if (hub || BCScene) return;
    hub = [BCObserverHub new];
    [hub update];
    hub.thread = [[NSThread alloc] initWithTarget:hub selector:@selector(run) object:nil];
    hub.thread.name = @"bloodcirculation AX notifications";
    hub.thread.qualityOfService = NSQualityOfServiceUserInitiated;
    [hub.thread start];
}
void BCObserveRefresh(void) { [hub update]; }
void BCObserveStop(void) {
    hub.stopping = YES;
    hub = nil;
}

static dispatch_source_t configWatch;
static NSString *watched;
void BCSetConfigWatch(NSString *path) {
    NSString *dir = [[path stringByResolvingSymlinksInPath] stringByDeletingLastPathComponent];
    if ([dir isEqual:watched]) return;
    if (configWatch) { dispatch_source_cancel(configWatch); configWatch = nil; }
    watched = nil;
    if (!dir.length || BCScene) return;
    int fd = open(dir.fileSystemRepresentation,O_EVTONLY|O_CLOEXEC);
    if (fd < 0) return;
    configWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,fd,
        DISPATCH_VNODE_WRITE|DISPATCH_VNODE_DELETE|DISPATCH_VNODE_RENAME,dispatch_get_main_queue());
    if (!configWatch) { close(fd); return; }
    watched = [dir copy];
    // The support directory may also contain the journal, so only wake the
    // worker when the config's own timestamp, inode or byte count changes.
    __block NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    dispatch_source_set_event_handler(configWatch,^{
        NSDictionary *next = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
        if ((next || attrs) && ![attrs isEqual:next]) { attrs = next; BCPost(BC_SYSTEM,@"config"); }
    });
    dispatch_source_set_cancel_handler(configWatch,^{ close(fd); });
    dispatch_resume(configWatch);
}
