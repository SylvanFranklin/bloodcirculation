// Read-only timing of the release adapter. Keep sampled attributes in
// process. Only aggregate times and counts are printed.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

extern char *circulation_request(const char *operation, const char *data);
static int sample(void) {
    NSMutableArray *times = [NSMutableArray array];
    NSUInteger apps = 0, unavailable = 0, windows = 0;
    for (int i=0;i<22;++i) @autoreleasepool {
        double start = NSProcessInfo.processInfo.systemUptime;
        char *json = circulation_request("survey","background");
        if (!json) return 1;
        double elapsed = (NSProcessInfo.processInfo.systemUptime-start)*1000;
        if (i >= 2) [times addObject:@(elapsed)];
        NSData *data = [NSData dataWithBytes:json length:strlen(json)];
        free(json);
        NSDictionary *scan = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![scan[@"complete"] boolValue]) return 2;
        for (NSDictionary *app in scan[@"apps"]) {
            ++apps;
            if (![app[@"status"] isEqual:@"complete"]) ++unavailable;
            windows += [app[@"windows"] count];
        }
    }
    [times sortUsingSelector:@selector(compare:)];
    printf("20 warm surveys, p50 %.2f ms, p95 %.2f ms, %.1f apps, %.1f windows, %.1f unavailable per survey\n",
        [times[9] doubleValue],[times[18] doubleValue],apps/22.,windows/22.,unavailable/22.);
    return 0;
}
int main(void) {
    @autoreleasepool {
        if (!AXIsProcessTrusted()) return 77;
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        __block int result = 1;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            int rc = sample();
            dispatch_async(dispatch_get_main_queue(),^{
                result = rc;
                [NSApp stop:nil];
                [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
                    modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
            });
        });
        [NSApp run];
        return result;
    }
}
