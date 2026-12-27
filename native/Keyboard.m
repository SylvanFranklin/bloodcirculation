// Carbon virtual keys for the physical number row. Translated characters for
// every other printable shortcut follow the user's current keyboard layout.
#import "Circulation.h"

static NSDictionary<NSString *, NSNumber *> *fixedKeys(void) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{@"1":@18, @"2":@19, @"3":@20, @"4":@21, @"5":@23, @"6":@22, @"7":@26,
                @"8":@28, @"9":@25, @"0":@29, @"left":@123, @"right":@124, @"up":@126,
                @"down":@125, @"return":@36, @"tab":@48, @"space":@49, @"backspace":@51,
                @"escape":@53, @"forwarddelete":@117, @"home":@115, @"end":@119,
                @"pageup":@116, @"pagedown":@121, @"f1":@122, @"f2":@120, @"f3":@99,
                @"f4":@118, @"f5":@96, @"f6":@97, @"f7":@98, @"f8":@100, @"f9":@101,
                @"f10":@109, @"f11":@103, @"f12":@111};
    });
    return map;
}

NSString *BCRecordedKey(unsigned short code) {
    for (NSString *key in fixedKeys()) if (fixedKeys()[key].unsignedShortValue == code) return key;
    return BCKeyName(code,NO);
}

static NSData *layoutData(void) {
    TISInputSourceRef src = TISCopyCurrentKeyboardLayoutInputSource();
    if (!src) return nil;
    NSData *layout = [(__bridge NSData *)TISGetInputSourceProperty(src,kTISPropertyUnicodeKeyLayoutData) copy];
    CFRelease(src);
    return layout;
}
static NSString *translate(NSData *data, UInt16 code, UInt32 mods) {
    if (!data.length) return @"";
    UInt32 state = 0;
    UniChar chars[8];
    UniCharCount length = 0;
    OSStatus status = UCKeyTranslate(data.bytes,code,kUCKeyActionDisplay,(mods >> 8) & 0xff,
        LMGetKbdType(),kUCKeyTranslateNoDeadKeysMask,&state,8,&length,chars);
    if (status || !length || chars[0] < 0x20 || chars[0] == 127) return @"";
    return [[NSString stringWithCharacters:chars length:length] lowercaseString];
}
NSString *BCKeyName(CGKeyCode code, BOOL shifted) {
    return translate(layoutData(),code,shifted ? shiftKey : 0);
}

static BOOL characterKey(int code) {
    return (code >= 0 && code < 48 && code != kVK_Return) || code == 50 ||
           code == kVK_JIS_Yen || code == kVK_JIS_Underscore;
}

static NSSet<NSNumber *> *reservedSymbols(NSData *data) {
    static NSData *prior;
    static NSSet *reserved;
    if (reserved && [prior isEqualToData:data]) return reserved;
    NSMutableSet *plain = [NSMutableSet set], *skip = [NSMutableSet set];
    for (int i=0;i<128;++i) if (characterKey(i)) {
        [plain addObject:translate(data,i,0)];
        [plain addObject:translate(data,i,shiftKey)];
    }
    for (int i=0;i<128;++i) if (characterKey(i)) {
        for (NSNumber *mods in @[@(optionKey),@(optionKey | shiftKey)]) {
            NSString *s = translate(data,i,mods.unsignedIntValue);
            if (s.length == 1 && [@"@[]{}|\\~" containsString:s] && ![plain containsObject:s])
                [skip addObject:@((i << 1) | ((mods.intValue & shiftKey) != 0))];
        }
    }
    prior = data;
    reserved = [skip copy];
    return reserved;
}
BOOL BCOptionSymbols(void) { return reservedSymbols(layoutData()).count != 0; }

static UInt32 carbonModifiers(unsigned mask) {
    return ((mask & 1) ? optionKey : 0) | ((mask & 2) ? shiftKey : 0) |
           ((mask & 4) ? controlKey : 0) | ((mask & 8) ? cmdKey : 0);
}

static NSArray *translated(NSArray *entries) {
    NSData *data = layoutData();
    NSSet *skip = reservedSymbols(data);
    NSMutableDictionary *keys = [NSMutableDictionary dictionary];
    for (int shifted=0;shifted<=1;++shifted) {
        for (int code=0;code<=127;++code) if (characterKey(code)) {
            NSString *ch = translate(data, code, shifted ? shiftKey : 0);
            if (ch.length && !keys[ch]) keys[ch] = @[@(code),@(shifted)];
        }
    }
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *plan = [NSMutableArray array];
    for (BCDict item in entries) {
        NSString *key = item[@"chord"][@"key"];
        NSNumber *code = fixedKeys()[key] ?: [keys[key] firstObject];
        // Unavailable built-ins can be skipped on non-Latin layouts.
        // An explicit new binding must never silently displace a live key.
        if (!code) {
            if ([item[@"builtin"] boolValue] || [item[@"command"] isEqual:@"none"]) continue;
            return nil;
        }
        uint32_t mods = [item[@"chord"][@"mods"] unsignedIntValue];
        if (!fixedKeys()[key] && [keys[key][1] boolValue]) mods |= 2;
        if ([item[@"builtin"] boolValue] && (mods & 13) == 1 &&
            [skip containsObject:@((code.intValue << 1) | ((mods & 2) != 0))]) continue;
        NSNumber *combo = @((mods << 8) | code.unsignedIntValue);
        if ([seen containsObject:combo]) {
            if ([item[@"builtin"] boolValue]) continue;
            return nil;
        }
        [seen addObject:combo];
        if ([item[@"command"] isEqualToString:@"none"]) continue;
        [plan addObject:@{@"code":code, @"mask":@(carbonModifiers(mods)), @"command":item[@"command"]}];
    }
    return plan;
}

static NSMutableArray<NSValue *> *registrations;
static NSArray *activeKeys;
static EventHandlerRef keyHandler;
static int keySerial;
static UInt32 heldTransfer;

static OSStatus deliverKey(EventHotKeyID key, UInt32 kind) {
    if (key.signature != 0x42434c54 || (int)(key.id >> 16) != keySerial) return eventNotHandledErr;
    unsigned i = key.id & 65535;
    if (i >= activeKeys.count) return eventNotHandledErr;
    if (kind == kEventHotKeyReleased) {
        if (heldTransfer == key.id) heldTransfer = 0;
        return noErr;
    }
    NSString *command = activeKeys[i][@"command"];
    BOOL transfer = [command hasPrefix:@"move-workspace "];
    // A repeat on two monitors immediately undoes the move. Use key-up
    // instead of a timer so two deliberate presses still move twice.
    if (transfer && heldTransfer == key.id) return noErr;
    if (BCPort.post && !BCScene && !BCSleeping && (!BCOverview || transfer)) {
        if (transfer) heldTransfer = key.id;
        if (BCPort.post(BC_COMMAND,command.UTF8String) < 0) NSBeep();
    }
    return noErr;
}

static OSStatus onHotKey(EventHandlerCallRef call, EventRef event, void *ctx) {
    (void)call; (void)ctx;
    EventHotKeyID key;
    if (GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof key,NULL,&key) != noErr)
        return eventNotHandledErr;
    return deliverKey(key,GetEventKind(event));
}

static NSArray *saved;
static void unbind(void) {
    heldTransfer = 0;
    for (NSValue *box in registrations) UnregisterEventHotKey(box.pointerValue);
    [registrations removeAllObjects];
    activeKeys = nil;
}
static BOOL bindKeys(NSArray *plan) {
    if (!plan.count || plan.count > UINT16_MAX) return NO;
    if ([activeKeys isEqualToArray:plan]) return YES;
    if (!keyHandler) {
        EventTypeSpec events[] = {{kEventClassKeyboard,kEventHotKeyPressed}, {kEventClassKeyboard,kEventHotKeyReleased}};
        if (InstallApplicationEventHandler(onHotKey,2,events,NULL,&keyHandler)) return NO;
    }
    unbind();
    keySerial = keySerial == 65535 ? 1 : keySerial + 1;
    registrations = [NSMutableArray arrayWithCapacity:plan.count];
    for (unsigned i=0;i<plan.count;++i) {
        BCDict key = plan[i];
        EventHotKeyID ident = {0x42434c54, ((uint32_t)keySerial << 16) | i};
        EventHotKeyRef ref = NULL;
        OSStatus err = RegisterEventHotKey([key[@"code"] unsignedIntValue],[key[@"mask"] unsignedIntValue],
                                          ident,GetApplicationEventTarget(),0,&ref);
        if (err || !ref) { unbind(); return NO; }
        [registrations addObject:[NSValue valueWithPointer:ref]];
    }
    activeKeys = plan;
    return YES;
}

typedef NS_ENUM(NSInteger, BCKeysResult) { BCKeysLost, BCKeysRetained, BCKeysInstalled };

// bindKeys may have registered a prefix before a collision. It unregisters
// that prefix. Restore the complete old set or signal the worker to pause.
static BCKeysResult replaceKeys(NSArray *plan) {
    NSArray *previous = activeKeys ?: saved;
    BOOL suspended = BCRecording() || BCPracticing();
    BOOL ok = plan.count && bindKeys(plan);
    if (!ok && previous && !activeKeys && !suspended) bindKeys(previous);
    if (suspended && activeKeys) { saved = activeKeys; unbind(); }
    if (ok) return BCKeysInstalled;
    return activeKeys || (suspended && saved) ? BCKeysRetained : BCKeysLost;
}

NSString *BCInputRequest(NSString *op, NSString *body) {
    if ([op isEqual:@"restore-command-tab"]) {
        BCMainSync(^{ BCReleaseCommandTab(); });
        return @"Native Command+Tab is enabled";
    }
    if ([op isEqual:@"key-plan"]) {
        __block NSArray *plan;
        BCMainSync(^{ plan = translated(BCParse(body)[@"keys"]); });
        return plan ? BCJSON(plan) : BCError(@"Custom shortcuts conflict or are unavailable on this keyboard");
    }
    if ([op isEqual:@"hotkeys"] || [op isEqual:@"try-hotkeys"]) {
        if (BCScene || !BCPort.worker || !AXIsProcessTrusted()) return BCError(@"Cannot register shortcuts");
        __block BCKeysResult result;
        NSArray *keys = BCParse(body)[@"keys"];
        BCMainSync(^{
            result = replaceKeys(translated(keys));
            if (result == BCKeysInstalled) {
                BCObserveStart();
                if (!BCEnablePointer()) BCPost(BC_SYSTEM, @"tap-failed");
            }
            if (result == BCKeysLost && [op isEqual:@"try-hotkeys"]) BCPost(BC_SYSTEM, @"hotkey-loss");
        });
        if (result == BCKeysRetained && ![op isEqual:@"try-hotkeys"]) return @"previous";
        return result == BCKeysInstalled ? @"" : BCError(@"Hotkeys unavailable");
    }
    if ([op isEqual:@"disable"]) {
        BCMainSync(^{
            saved = nil;
            unbind();
            BCDisablePointer();
            BCObserveStop();
        });
        return @"";
    }
    return nil;
}

void BCSuspendHotkeys(BOOL suspend) {
    if (suspend) {
        if (!saved && activeKeys) { saved = activeKeys; unbind(); }
        if (BCSwitchActive()) BCSwitchKey(@"cancel");
    } else if (saved) {
        if (!activeKeys && !bindKeys(saved)) BCPost(BC_SYSTEM,@"hotkey-loss");
        saved = nil;
    }
}
