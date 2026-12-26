// Exercise the production registration/rollback logic with an in-memory
// Carbon replacement. No event handlers, event taps or hotkeys are installed.
#import "../native/Circulation.h"
#import <assert.h>
static BOOL held[128], conflict[128], recording;
static OSStatus registerKey(unsigned code, EventHotKeyID ident, EventHotKeyRef *out) {
    assert(ident.signature && code < 128);
    if (conflict[code] || held[code]) return -1;
    held[code] = YES;
    *out = (EventHotKeyRef)&held[code];
    return noErr;
}
static OSStatus releaseKey(EventHotKeyRef key) {
    assert(*(BOOL *)key);
    *(BOOL *)key = NO;
    return noErr;
}
BOOL BCRecording(void) { return recording; }
BOOL BCPracticing(void) { return NO; }
BOOL BCSwitchActive(void) { return NO; }
void BCSwitchKey(NSString *code) { (void)code; assert(NO); }
void BCPost(int kind, NSString *text) { (void)kind; (void)text; assert(NO); }
BOOL BCScene, BCOverview, BCSleeping;
BCCallbacks BCPort;
#define RegisterEventHotKey(code,mods,ident,dest,options,out) registerKey(code,ident,out)
#define UnregisterEventHotKey(ref) releaseKey(ref)
#undef InstallApplicationEventHandler
#define InstallApplicationEventHandler(fn,n,events,ctx,out) ((void)(fn),(void)(events),*(out)=(EventHandlerRef)1,noErr)
#import "../native/Keyboard.m"

static NSDictionary *entry(int code) {
    return @{@"code":@(code),@"mask":@1,@"command":@"switch 1"};
}

int main(void) {
    @autoreleasepool {
        NSArray *old = @[entry(1),entry(2)], *next = @[entry(3),entry(4)];
        assert(replaceKeys(old) == BCKeysInstalled && held[1] && held[2]);
        int serial = keySerial;
        assert(replaceKeys(old) == BCKeysInstalled && keySerial == serial);
        conflict[4] = YES;
        assert(replaceKeys(next) == BCKeysRetained && held[1] && held[2] && !held[3] && !held[4]);
        assert(replaceKeys(nil) == BCKeysRetained && [activeKeys isEqual:old]);
        recording = YES;
        BCSuspendHotkeys(YES);
        assert(!held[1] && !held[2]);
        assert(replaceKeys(next) == BCKeysRetained && [saved isEqual:old] && !held[3]);
        conflict[4] = NO;
        assert(replaceKeys(next) == BCKeysInstalled && [saved isEqual:next] && !held[3] && !held[4]);
        recording = NO;
        BCSuspendHotkeys(NO);
        assert(held[3] && held[4]);
        conflict[2] = YES;
        conflict[4] = YES;
        assert(replaceKeys(old) == BCKeysLost && !activeKeys && !saved);
        for (unsigned i=0;i<128;++i) assert(!held[i]);
        puts("PASS shortcut rollback, recording suspension, conflict and total registration loss");
    }
}
