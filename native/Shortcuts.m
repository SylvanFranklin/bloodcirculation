#import "Settings.h"

static BCDict recording;
static __weak NSButton *tray;
static NSString *previousLabel;

BOOL BCRecording(void) { return recording != nil; }
void BCStopRecording(void) {
    if (!recording) return;
    if (tray && previousLabel) { tray.title = previousLabel; tray.bezelColor = nil; }
    tray = nil; previousLabel = nil;
    recording = nil;
    BCSuspendHotkeys(NO);
}
static void capture(BCDict binding, NSButton *button) {
    if (recording == binding) { BCStopRecording(); return; }
    BCStopRecording();
    recording = binding;
    tray = button; previousLabel = button.title;
    button.title = @"Press keys…";
    button.bezelColor = BCAccent();
    BCSuspendHotkeys(YES);
}
static BOOL numberPad(unsigned short code) {
    switch (code) {
        case 65: case 67: case 69: case 71: case 75: case 76: case 78: case 81: case 82: case 83: case 84:
        case 85: case 86: case 87: case 88: case 89: case 91: case 92: case 95: return YES;
        default: return NO;
    }
}

void BCRecordKey(unsigned short code, unsigned mask) {
    if (!recording) return;
    if (code == kVK_Escape) { BCStopRecording(); return; }
    BOOL clear = code == kVK_Delete || code == kVK_ForwardDelete;
    if (!clear && (numberPad(code) || !(mask & 13))) {
        BCNotify(@"Use Option, Control or Command with a non-keypad key.");
        return;
    }
    NSString *key = BCRecordedKey(code);
    if (!clear && (!key.length || [key isEqual:@"+"])) {
        BCNotify(@"That physical key is unavailable on this keyboard layout.");
        return;
    }
    NSString *title = recording[@"command"];
    BCDict old = recording[@"chord"];
    NSString *raw = clear ? @"" : BCChord(@{@"mods":@(mask),@"key":key},YES);
    NSString *shifted = BCKeyName(code,YES);
    if (!clear) for (BCDict item in BCState[@"bindings"]) {
        BCDict chord = item[@"chord"];
        if ([item[@"command"] isEqual:@"none"]) continue;
        unsigned other = [chord[@"mods"] unsignedIntValue];
        BOOL direct = mask == other && [key isEqual:chord[@"key"]];
        BOOL equivalent = (mask & 2) && mask == (other | 2) && [shifted isEqual:chord[@"key"]];
        if (direct || equivalent) {
            if ([chord isEqual:old]) { BCStopRecording(); return; }
            BCNotify([@"Shortcut already in use for " stringByAppendingString:item[@"command"]]);
            return;
        }
    }
    BCStopRecording();
    if (old) BCEdit(@"shortcuts",@[@"bind",BCChord(old,YES),raw,title]);
    else if (!clear) BCEdit(@"shortcuts",@[@"add",raw,title]);
}

static NSString *readable(NSString *command) {
    NSString *fixed = @{@"back-and-forth":@"Previous workspace",@"float":@"Toggle floating",@"pin":@"Toggle pin",
        @"fullscreen":@"Toggle fullscreen layout",@"layout":@"Rotate layout",@"balance":@"Balance split",
        @"focus prev":@"Previous window",@"focus next":@"Next window",@"scratchpad toggle":@"Show or hide scratchpad",
        @"scratchpad mark":@"Add to or remove from scratchpad"}[command];
    if (fixed) return fixed;
    for (NSArray *pair in @[@[@"switch ",@"Switch to workspace "],@[@"move ",@"Move to workspace "],
         @[@"move-tab ",@"Send tab to workspace "],@[@"move-direction ",@"Move tile "],@[@"move-workspace ",@"Move workspace "],
         @[@"focus ",@"Focus "],@[@"resize ",@"Resize "]]) {
        if ([command hasPrefix:pair[0]]) return [pair[1] stringByAppendingString:[command substringFromIndex:[pair[0] length]]];
    }
    return command;
}
static void addShortcut(NSWindow *owner, NSButton *button) {
    NSAlert *sheet = [NSAlert new];
    sheet.messageText = @"Add a shortcut";
    sheet.informativeText = @"Enter a window command such as “move 2 --follow”, then press a key combination.";
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(0,0,330,26);
    field.placeholderString = @"focus next";
    sheet.accessoryView = field;
    [sheet addButtonWithTitle:@"Record"];
    [sheet addButtonWithTitle:@"Cancel"];
    [sheet beginSheetModalForWindow:owner completionHandler:^(NSModalResponse response) {
        NSString *value = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (response == NSAlertFirstButtonReturn && value.length) {
            dispatch_async(dispatch_get_main_queue(),^{ capture(@{@"command":value},button); });
        }
    }];
}

@implementation BCPreferences (Recording)
- (void)cancelRecording { BCStopRecording(); }
- (void)shortcuts {
    [self section:@"Keyboard" key:@"hotkeys"];
    self.anchors[@"keybindings"] = self.anchors[@"hotkeys"];
    NSView *row = [self row:@"Base modifier" info:@"Applies to the built-in shortcuts." key:@"modifier" width:196];
    NSArray *choices = @[@[@"alt",@"⌥  Option"],@[@"ctrl+alt",@"⌃⌥  Control Option"],@[@"ctrl+alt+cmd",@"⌃⌥⌘  All three"],
                         @[@"ctrl",@"⌃  Control"],@[@"cmd",@"⌘  Command"],@[@"alt+cmd",@"⌥⌘  Option Command"],@[@"ctrl+cmd",@"⌃⌘  Control Command"]];
    NSString *mod = BCChord(@{@"mods":BCState[@"modifier"]},YES);
    [row addSubview:BCPicker(NSMakeRect(BCContent-209,14,195,26),choices,mod,^(NSString *name){
        BCEdit(@"shortcuts",@[@"modifier",name]);
    })];
    row = [self row:@"Use default shortcuts" info:@"Custom bindings always take priority." key:@"defaults" width:60];
    NSNumber *defaults = BCState[@"shortcuts"][@"defaults"] ?: @YES;
    BCSwitch(row,defaults.boolValue,^(BOOL on){ BCEdit(@"shortcuts",@[@"defaults",on ? @"true" : @"false"]); });
    row = [self row:@"Keep apps visible on Option-click" info:nil key:@"option_click_keep_visible" width:60];
    BCSwitch(row,[BCState[@"keep_visible"] boolValue],^(BOOL on){ BCEdit(@"shortcuts",@[@"option_click_keep_visible",on ? @"true" : @"false"]); });
    if ([BCState[@"secure_input"] boolValue]) [self note:@"Secure Input is on. Shortcuts that include Control or Command still work."];
    [self section:@"Bindings" key:@"bindings"];
    row = [self row:@"Custom shortcut" info:@"Escape cancels recording. Delete clears a binding." key:nil width:230];
    __weak NSWindow *window = self.window;
    [row addSubview:BCButton(@"Reset to defaults",NSMakeRect(340,14,126,28),^{
        BCConfirm(@"Reset shortcuts?",@"This removes custom bindings and restores the default modifier and shortcuts.",@"Reset",^{
            BCEdit(@"shortcuts",@[@"reset"]);
        });
    })];
    NSButton *add = BCButton(@"Add…",NSMakeRect(472,14,103,28),nil);
    BCAction(add,^(NSButton *sender){ addShortcut(window,sender); });
    [row addSubview:add];
    for (BCDict binding in BCState[@"bindings"]) {
        NSString *command = binding[@"command"];
        if ([command isEqual:@"none"]) continue;
        NSString *name = readable(command);
        row = [self row:name info:nil key:nil width:175];
        row.toolTip = command;
        NSButton *key = BCButton(BCChord(binding[@"chord"],NO),NSMakeRect(438,8,137,27),nil);
        key.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        [key setAccessibilityLabel:[@"Record shortcut for " stringByAppendingString:name]];
        BCAction(key,^(NSButton *sender){ capture(binding,sender); });
        [row addSubview:key];
        if (![binding[@"builtin"] boolValue]) [row addSubview:BCLabel(@"Custom",NSMakeRect(375,14,60,17),11,NSFontWeightMedium,BCAccent())];
    }
}
@end
