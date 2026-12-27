// Shared value-only adapter. Synchronous main-queue work is confined to
// AppKit and Carbon UI operations. AX messaging stays on worker lanes.
#import "Circulation.h"
#import <libproc.h>
#import <IOKit/IOKitLib.h>
#import <unistd.h>

BCCallbacks BCPort;
BOOL BCSleeping, BCOverview, BCScene;

void BCMainSync(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

void BCPost(int kind, NSString *text) {
    if (BCPort.post && !BCScene) BCPort.post(kind, text.UTF8String ?: "");
}
void BCWake(void) { BCPost(BC_INVALIDATE, @""); }

NSString *BCString(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
NSString *BCError(NSString *reason) { return [@"error\n" stringByAppendingString:reason]; }
NSString *BCJSON(id value) {
    if (!value || ![NSJSONSerialization isValidJSONObject:value]) return BCError(@"Invalid native response");
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : BCError(@"Cannot encode native response");
}
id BCParse(NSString *value) {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    return data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}
BCDict BCFrame(CGRect f) {
    return @{@"x": @(llround(f.origin.x)), @"y": @(llround(f.origin.y)),
             @"width": @(llround(f.size.width)), @"height": @(llround(f.size.height))};
}
CGRect BCRect(BCDict f) {
    return CGRectMake([f[@"x"] doubleValue], [f[@"y"] doubleValue], [f[@"width"] doubleValue], [f[@"height"] doubleValue]);
}
NSRect BCCocoaFrame(BCDict frame) {
    CGRect f = BCRect(frame);
    f.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - CGRectGetMaxY(f);
    return f;
}
NSPoint BCPointer(void) {
    NSPoint p = NSEvent.mouseLocation;
    p.y = NSMaxY(NSScreen.screens.firstObject.frame) - p.y;
    return p;
}

NSArray *BCScreens(void) {
    __block NSMutableArray *screens = [NSMutableArray array];
    BCMainSync(^{
        NSArray<NSScreen *> *connected = NSScreen.screens;
        CGFloat top = NSMaxY(connected.firstObject.frame);
        for (NSScreen *s in connected) {
            CGDirectDisplayID number = [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
            CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(number);
            NSString *key = uuid ? CFBridgingRelease(CFUUIDCreateString(NULL, uuid)) : @(number).stringValue;
            if (uuid) CFRelease(uuid);
            NSRect f = s.visibleFrame, bounds = s.frame;
            f.origin.y = top - NSMaxY(f);
            bounds.origin.y = top - NSMaxY(bounds);
            if (f.size.width < 1 || f.size.height < 1) continue;
            BCDict display = @{@"id":key, @"name":s.localizedName ?: @"Display",
                              @"frame":BCFrame(f), @"is_main":BCB(s == connected.firstObject)};
            [screens addObject:@{@"display":display, @"bounds":BCFrame(bounds), @"builtin":BCB(CGDisplayIsBuiltin(number) != 0)}];
        }
    });
    return screens;
}

BCDict BCAppIdentity(NSRunningApplication *app) {
    if (!app || app.processIdentifier <= 0) return nil;
    uint64_t stamp = 0;
    if (app.launchDate) stamp = llround(app.launchDate.timeIntervalSince1970 * 1000.0);
    else {
        struct proc_bsdinfo p = {0};
        if (proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &p, sizeof p) == sizeof p)
            stamp = p.pbi_start_tvsec * 1000 + p.pbi_start_tvusec / 1000;
    }
    return @{@"pid":@(app.processIdentifier), @"launched_at":@(stamp)};
}

BOOL BCMatches(BCDict key) {
    pid_t pid = [key[@"pid"] intValue];
    if (pid <= 0 || pid == getpid() || ![key[@"launched_at"] unsignedLongLongValue]) return NO;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.terminated) return NO;
    BCDict now = BCAppIdentity(app);
    return llabs([now[@"launched_at"] longLongValue] - [key[@"launched_at"] longLongValue]) <= 2;
}

NSString *BCLogin(void) {
    if (![NSBundle.mainBundle.bundlePath.pathExtension isEqualToString:@"app"]) return @"unavailable";
    switch (SMAppService.mainAppService.status) {
        case SMAppServiceStatusEnabled: return @"enabled";
        case SMAppServiceStatusRequiresApproval: return @"requires-approval";
        // A main app can report NotFound before its first registration.
        case SMAppServiceStatusNotFound:
        case SMAppServiceStatusNotRegistered: return @"disabled";
        default: return @"unavailable";
    }
}

static NSString *otherManager(void) {
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.processIdentifier == getpid() || app.terminated) continue;
        NSString *key = app.bundleIdentifier.lowercaseString;
        if ([key isEqualToString:@"anomaly.spaceman"] || [key isEqualToString:@"com.kitlangton.spaceman"])
            return @"Spaceman";
        if ([key isEqualToString:@"local.sylvan.bloodcirculation"]) {
            // The CLI, offscreen renders and test hosts share the agent's
            // bundle ID. Pausing for them would unpark the entire desktop.
            if (!app.finishedLaunching || app.activationPolicy == NSApplicationActivationPolicyProhibited ||
                [app.executableURL.lastPathComponent isEqual:@"bloodcirculation"]) continue;
            return @"bloodcirculation";
        }
        if ([key isEqualToString:@"bobko.aerospace"] || [key isEqualToString:@"com.nikitabobko.aerospace"] ||
            [key isEqualToString:@"com.amethyst.amethyst"]) return app.localizedName ?: @"Window manager";
    }
    return @"";
}

// Access only the secure-input owner for this console user. No input text,
// window attributes, process arguments or executable paths are collected.
static pid_t inputOwner(void) {
    io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
    if (!root) return 0;
    id users = CFBridgingRelease(IORegistryEntryCreateCFProperty(root,CFSTR("IOConsoleUsers"),NULL,0));
    IOObjectRelease(root);
    if (![users isKindOfClass:NSArray.class]) return 0;
    for (BCDict user in users) {
        if (![user isKindOfClass:NSDictionary.class]) continue;
        NSNumber *owner = user[@"kCGSSessionUserIDKey"];
        if (owner && owner.unsignedIntValue != getuid()) continue;
        NSNumber *process = user[@"kCGSSessionSecureInputPID"];
        if ([process isKindOfClass:NSNumber.class] && process.intValue > 0) return process.intValue;
    }
    return 0;
}

static BCDict inputInfo(void) {
    BOOL secure = IsSecureEventInputEnabled();
    pid_t pid = secure ? inputOwner() : 0;
    NSRunningApplication *owner = pid > 0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:pid] : nil;
    return @{@"secure":BCB(secure),@"secure_pid":@(pid),@"secure_app":owner.localizedName ?: owner.bundleIdentifier ?: @""};
}

static NSString *systemInfo(void) {
    __block BCDict info;
    BCMainSync(^{
        NSMutableDictionary *snapshot = [inputInfo() mutableCopy];
        [snapshot addEntriesFromDictionary:@{@"accessibility":BCB(AXIsProcessTrusted()),
                 @"other":otherManager(), @"legacy_dir":[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Spaceman"], @"login":BCLogin(), @"option_symbols":BCB(BCOptionSymbols())}];
        info = snapshot;
    });
    return BCJSON(info);
}

NSString *BCSystemRequest(NSString *op, NSString *body) {
    if ([op isEqualToString:@"screens"]) return BCJSON(BCScreens());
    if ([op isEqualToString:@"input-info"]) return BCJSON(inputInfo());
    if ([op isEqualToString:@"system"]) return systemInfo();
    if ([op isEqualToString:@"wait"]) {
        [NSThread sleepForTimeInterval:MIN(1.0, MAX(0, body.integerValue)/1000.0)];
        return @"";
    }
    if ([op isEqualToString:@"categories"]) {
        NSMutableDictionary *categories = [NSMutableDictionary dictionary];
        for (NSString *key in BCParse(body)) {
            NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:key];
            if (!url) continue;
            NSString *category = BCString([[NSBundle bundleWithURL:url] objectForInfoDictionaryKey:@"LSApplicationCategoryType"]);
            if (category.length) categories[key] = category;
        }
        return BCJSON(categories);
    }
    if ([op isEqualToString:@"launch"]) {
        NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:body];
        if (!url) return BCError(@"Application not found");
        [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:NSWorkspaceOpenConfiguration.configuration
                                      completionHandler:nil];
        return @"";
    }
    if ([op isEqualToString:@"accessibility"]) {
        BCMainSync(^{
            NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES};
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
            NSURL *page = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
            [NSWorkspace.sharedWorkspace openURL:page];
        });
        return @"";
    }
    if ([op isEqualToString:@"toggle-login"]) {
        if ([BCLogin() isEqualToString:@"unavailable"]) return BCError(@"Launch at Login requires a signed app bundle");
        __block BOOL ok;
        BCMainSync(^{
            SMAppService *svc = SMAppService.mainAppService;
            if (svc.status == SMAppServiceStatusRequiresApproval) {
                [SMAppService openSystemSettingsLoginItems];
                ok = YES;
            } else ok = svc.status == SMAppServiceStatusEnabled ? [svc unregisterAndReturnError:NULL] : [svc registerAndReturnError:NULL];
        });
        return ok ? BCLogin() : BCError(@"Cannot change Launch at Login");
    }
    return nil;
}

__attribute__((visibility("default")))
char *circulation_request(const char *operation, const char *data) {
    @autoreleasepool {
        @try {
            NSString *op = [NSString stringWithUTF8String:operation];
            NSString *body = [NSString stringWithUTF8String:data];
            NSString *reply = BCSystemRequest(op,body) ?: BCWindowRequest(op,body) ?:
                              BCInputRequest(op,body) ?: BCUIRequest(op,body) ?: BCError(@"Unknown macOS operation");
            return strdup(reply.UTF8String ?: "error\nCannot encode reply");
        } @catch (NSException *exception) {
            // An exception can carry app-provided text. Do not return or log it.
            (void)exception;
            return strdup("error\nmacOS operation unavailable");
        }
    }
}
