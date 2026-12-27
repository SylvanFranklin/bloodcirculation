#import "Settings.h"

static BCPreferences *preferences;
static NSArray *panes(void) {
    return @[
        @[@"general",@"General",@"gearshape",@"Control how bloodcirculation runs on your Mac."],
        @[@"layout",@"Layout",@"rectangle.split.2x1",@"Choose how tiles divide the available space."],
        @[@"rules",@"Rules",@"arrow.triangle.branch",@"Rules run from top to bottom. The first match wins."],
        @[@"workspaces",@"Workspaces",@"square.grid.2x2",@"Choose a display and an optional launch app for each workspace."],
        @[@"shortcuts",@"Shortcuts",@"command",@"Select a shortcut to record a new key combination."],
        @[@"activity",@"Activity",@"waveform.path.ecg",@"Recent layout changes and recovery events on this Mac."],
        @[@"labs",@"Labs",@"flask",@"Try experimental features individually."],
        @[@"setup",@"Setup tour",@"sparkles",@"Get started, practice switching and preview your workspaces."],
        @[@"playground",@"Playground",@"play.rectangle",@"Explore the workspace controls with example windows."]
    ];
}
static NSArray *descriptor(NSString *pane) {
    for (NSArray *info in panes()) if ([info[0] isEqual:pane]) return info;
    return panes().firstObject;
}

id BCPref(NSString *key) {
    if ([key hasPrefix:@"labs."]) return BCState[@"labs"][[key substringFromIndex:5]];
    if ([key hasPrefix:@"gaps."]) return BCState[@"prefs"][@"gaps"][[key substringFromIndex:5]];
    return BCState[@"prefs"][key];
}
void BCChange(NSString *key, NSString *value) {
    BCEdit(@"config",@[@"set",key,value]);
}
void BCShowFile(NSString *path) {
    if (BCScene || !path.length) return;
    NSString *existing = [NSFileManager.defaultManager fileExistsAtPath:path] ? path : path.stringByDeletingLastPathComponent;
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:existing]]];
}
void BCConfirm(NSString *title, NSString *description, NSString *confirm, dispatch_block_t block) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title; alert.informativeText = description;
    [alert addButtonWithTitle:confirm];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:preferences.window completionHandler:^(NSModalResponse response){
        if (response == NSAlertFirstButtonReturn) block();
    }];
}

NSSwitch *BCSwitch(NSView *parent, BOOL on, void (^action)(BOOL)) {
    NSSwitch *toggle = [[NSSwitch alloc] initWithFrame:NSMakeRect(NSWidth(parent.bounds)-54,NSMidY(parent.bounds)-12,38,24)];
    toggle.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    if ([parent.subviews.firstObject isKindOfClass:NSTextField.class])
        [toggle setAccessibilityLabel:[(NSTextField *)parent.subviews.firstObject stringValue]];
    BCAction(toggle,^(NSSwitch *sender){ action(sender.state == NSControlStateValueOn); });
    [parent addSubview:toggle];
    return toggle;
}

NSPopUpButton *BCPicker(NSRect frame, NSArray *options, id current, void (^action)(id)) {
    NSPopUpButton *picker = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    picker.font = [NSFont systemFontOfSize:12];
    for (id option in options) {
        BOOL pair = [option isKindOfClass:NSArray.class];
        id value = pair ? option[0] : option;
        NSString *name = pair ? option[1] : [value description].capitalizedString;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name action:NULL keyEquivalent:@""];
        item.representedObject = value;
        [picker.menu addItem:item];
        if ([value isEqual:current]) [picker selectItem:item];
    }
    if (action) BCAction(picker,^(NSPopUpButton *sender){ action(sender.selectedItem.representedObject); });
    return picker;
}

void BCField(NSView *row, NSInteger width, NSString *value, NSString *placeholder, void (^action)(NSString *)) {
    NSTextField *field = [NSTextField textFieldWithString:value];
    field.frame = NSMakeRect(NSWidth(row.bounds)-width-16,NSMidY(row.bounds)-12,width,24);
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.placeholderString = placeholder;
    field.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    field.alignment = NSTextAlignmentRight;
    [field setAccessibilityLabel:placeholder];
    [(NSCell *)field.cell setSendsActionOnEndEditing:YES];
    BCAction(field,^(NSTextField *sender){
        NSString *newValue = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![newValue isEqual:value]) action(newValue);
    });
    [row addSubview:field];
}

static NSArray *revision(NSString *pane) {
    NSMutableArray *fields = [NSMutableArray arrayWithArray:@[BCState[@"config_stamp"] ?: @0,BCState[@"config_ok"] ?: @NO,
        BCState[@"agent"] ?: @{},BCState[@"secure_input"] ?: @NO,BCState[@"setup"] ?: @{}]];
    if ([pane isEqual:@"workspaces"]) [fields addObject:BCState[@"screens"] ?: @[]];
    if ([pane isEqual:@"activity"]) [fields addObject:BCState[@"recent"] ?: @[]];
    return fields;
}
static NSButton *sideButton(NSArray *info, CGFloat y, BOOL selected) {
    NSString *pane = info[0];
    NSButton *button = BCButton([@"  " stringByAppendingString:info[1]],NSMakeRect(21,y,160,33),^{ [preferences go:pane highlight:nil]; });
    button.bordered = NO;
    button.alignment = NSTextAlignmentLeft;
    button.font = [NSFont systemFontOfSize:13 weight:selected ? NSFontWeightSemibold : NSFontWeightRegular];
    button.image = BCSymbol(info[2],14);
    button.imagePosition = NSImageLeading;
    button.imageHugsTitle = YES;
    button.contentTintColor = selected ? BCAccent() : NSColor.labelColor;
    return button;
}

@implementation BCPreferences
- (NSView *)compose:(NSString *)pane height:(CGFloat)height {
    if ([pane isEqual:@"tour"] || [pane isEqual:@"arrange"]) { self.tutorial = [pane isEqual:@"tour"] ? 1 : 2; pane = @"setup"; }
    if ([pane isEqual:@"updates"]) { self.highlight = @"updates"; pane = @"general"; }
    if ([pane isEqual:@"activity"] && ![BCPref(@"labs.activity") boolValue]) { self.highlight = @"activity"; pane = @"labs"; }
    NSArray *details = descriptor(pane);
    self.pane = details[0]; self.y = 0;
    self.anchors = [NSMutableDictionary dictionary];
    self.group = nil;
    self.revision = revision(self.pane);
    NSColor *surface = [NSColor colorWithName:@"Preferences background" dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        return dark ? [NSColor colorWithSRGBRed:.098 green:.098 blue:.11 alpha:1] :
                      [NSColor colorWithSRGBRed:.954 green:.954 blue:.965 alpha:1];
    }];
    NSView *root = BCBox(NSMakeRect(0,0,BCWidth,height),0,surface);
    self.canvas = root;
    NSView *side = BCBox(NSMakeRect(0,0,BCSide,height),0,[NSColor.labelColor colorWithAlphaComponent:.037]);
    self.sidebar = side;
    [root addSubview:side];
    [root addSubview:BCBox(NSMakeRect(BCSide-1,0,1,height),0,NSColor.separatorColor)];
    NSImageView *logo = [NSImageView imageViewWithImage:BCLogo(32,NO)];
    logo.frame = NSMakeRect(19,48,32,32);
    [side addSubview:logo];
    [side addSubview:BCLabel(@"bloodcirculation",NSMakeRect(60,48,133,18),14,NSFontWeightBold,NSColor.labelColor)];
    NSString *version = [@"Version " stringByAppendingString:BCString(BCState[@"agent"][@"version"])];
    [side addSubview:BCLabel(version,NSMakeRect(60,66,120,16),11,NSFontWeightRegular,NSColor.secondaryLabelColor)];
    CGFloat y = 108;
    for (NSArray *entry in panes()) {
        if ([entry[0] isEqual:@"activity"] && ![BCPref(@"labs.activity") boolValue]) continue;
        if ([entry[0] isEqual:@"setup"]) {
            [side addSubview:BCBox(NSMakeRect(19,y+8,BCSide-38,1),0,NSColor.separatorColor)];
            y += 19;
        }
        BOOL on = [entry[0] isEqual:self.pane];
        if (on) [side addSubview:BCBox(NSMakeRect(11,y,BCSide-22,33),9,[BCAccent() colorWithAlphaComponent:.12])];
        [side addSubview:sideButton(entry,y,on)];
        y += 36;
    }
    BOOL automatic = [BCState[@"agent"][@"automatic"] boolValue];
    NSString *status = BCScene ? @"Preview" : (automatic ? @"Tiling active" : @"Tiling paused");
    NSView *badge = BCBox(NSMakeRect(16,height-49,BCSide-32,32),10,[NSColor.labelColor colorWithAlphaComponent:.045]);
    [badge addSubview:BCBox(NSMakeRect(12,12,8,8),4,automatic ? NSColor.systemGreenColor : NSColor.systemOrangeColor)];
    [badge addSubview:BCLabel(status,NSMakeRect(29,8,124,18),12,NSFontWeightMedium,NSColor.secondaryLabelColor)];
    [side addSubview:badge];
    [root addSubview:BCLabel(details[1],NSMakeRect(BCSide+30,40,BCContent-20,36),25,NSFontWeightBold,NSColor.labelColor)];
    [root addSubview:BCLabel(details[3],NSMakeRect(BCSide+31,76,BCContent,22),13,NSFontWeightRegular,NSColor.secondaryLabelColor)];
    self.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(BCSide,109,BCWidth-BCSide,height-109)];
    self.scroll.drawsBackground = NO;
    self.scroll.hasVerticalScroller = YES;
    self.scroll.autohidesScrollers = YES;
    self.scroll.scrollerStyle = NSScrollerStyleOverlay;
    self.scroll.automaticallyAdjustsContentInsets = NO;
    self.doc = [[BCFlipped alloc] initWithFrame:NSMakeRect(0,0,BCWidth-BCSide,1)];
    if ([self.pane isEqual:@"general"]) [self general];
    else if ([self.pane isEqual:@"layout"]) [self layout];
    else if ([self.pane isEqual:@"rules"]) [self rules];
    else if ([self.pane isEqual:@"workspaces"]) [self workspaces];
    else if ([self.pane isEqual:@"shortcuts"]) [self shortcuts];
    else if ([self.pane isEqual:@"labs"]) [self experiments];
    else if ([self.pane isEqual:@"activity"]) [self activity];
    else if ([self.pane isEqual:@"playground"]) [self playground];
    else [self setup];
    [self.doc setFrameSize:NSMakeSize(BCWidth-BCSide,MAX(self.y+32,NSHeight(self.scroll.bounds)))];
    self.scroll.documentView = self.doc;
    [root addSubview:self.scroll];
    return root;
}
- (void)go:(NSString *)pane highlight:(NSString *)highlight {
    [self cancelRecording];
    if (![pane isEqual:self.pane]) BCEndPractice();
    if (![pane isEqual:self.pane]) { self.query = @""; self.tutorial = 0; }
    self.highlight = highlight;
    CGFloat height = NSHeight(self.window.contentView.bounds) ?: BCHeight;
    NSView *root = [self compose:pane height:height];
    self.window.contentView = root;
    if (self.highlight.length) {
        NSString *tag = [self.highlight stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
        NSView *row = self.anchors[tag] ?: self.anchors[[@"labs." stringByAppendingString:tag]];
        if (row) {
            NSRect rect = [row convertRect:row.bounds toView:self.doc];
            [self.doc scrollRectToVisible:NSInsetRect(rect,0,-12)];
            NSView *flash = BCBox(NSMakeRect(5,5,3,NSHeight(row.bounds)-10),1.5,BCAccent());
            [row addSubview:flash];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [flash removeFromSuperview]; });
        }
        self.highlight = nil;
    }
}
- (void)refresh {
    if (!self.window.visible || self.window.attachedSheet || BCRecording()) return;
    if ([self.window.firstResponder isKindOfClass:NSTextView.class]) return;
    if ([self.revision isEqual:revision(self.pane)]) return;
    NSPoint origin = self.scroll.contentView.bounds.origin;
    [self go:self.pane highlight:nil];
    [self.doc scrollPoint:origin];
}
- (void)section:(NSString *)title key:(NSString *)key {
    self.group = nil;
    if (self.y) self.y += 18;
    if (title.length) {
        NSTextField *heading = BCLabel(title,NSMakeRect(31,self.y+3,BCContent,20),13,NSFontWeightSemibold,NSColor.labelColor);
        [self.doc addSubview:heading];
        if (key) self.anchors[key] = heading;
        self.y += 28;
    }
}
- (NSView *)row:(NSString *)title info:(NSString *)info key:(NSString *)key width:(CGFloat)width {
    if (!self.group) {
        self.group = BCBox(NSMakeRect(30,self.y,BCContent,1),13,NSColor.controlBackgroundColor);
        [self.doc addSubview:self.group];
    }
    CGFloat h = info.length ? 56 : 43, y = self.y-NSMinY(self.group.frame);
    [self.group setFrameSize:NSMakeSize(BCContent,y+h)];
    if (y > 0) [self.group addSubview:BCBox(NSMakeRect(16,y,BCContent-32,1),0,[NSColor.labelColor colorWithAlphaComponent:.08])];
    NSView *row = [[BCFlipped alloc] initWithFrame:NSMakeRect(0,y,BCContent,h)];
    if (title.length) {
        NSTextField *text = BCLabel(title,NSMakeRect(16,info.length ? 10 : 13,BCContent-width-36,19),13,NSFontWeightMedium,NSColor.labelColor);
        text.toolTip = title;
        [row addSubview:text];
        if (info.length) {
            NSTextField *hint = BCLabel(info,NSMakeRect(16,30,BCContent-width-36,17),11.5,NSFontWeightRegular,NSColor.secondaryLabelColor);
            hint.toolTip = info;
            [row addSubview:hint];
        }
    }
    [self.group addSubview:row];
    if (key) self.anchors[key] = row;
    self.y += h;
    return row;
}
- (void)note:(NSString *)text {
    self.group = nil;
    NSTextField *label = BCLabel(text,NSMakeRect(33,self.y+7,BCContent-6,40),11.5,NSFontWeightRegular,NSColor.secondaryLabelColor);
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    CGFloat h = ceil([label.cell cellSizeForBounds:NSMakeRect(0,0,BCContent-6,999)].height);
    [label setFrameSize:NSMakeSize(BCContent-6,h)];
    [self.doc addSubview:label];
    self.y += h+9;
}
- (void)toggle:(NSString *)title info:(NSString *)info key:(NSString *)key {
    NSView *row = [self row:title info:info key:key width:56];
    BCSwitch(row,[BCPref(key) boolValue],^(BOOL on){ BCChange(key,on ? @"true" : @"false"); });
}
- (void)choice:(NSString *)title info:(NSString *)info key:(NSString *)key options:(NSArray *)options {
    NSView *row = [self row:title info:info key:key width:145];
    id current = BCPref(key);
    [row addSubview:BCPicker(NSMakeRect(BCContent-156,NSMidY(row.bounds)-13,143,26),options,current,
        ^(id value){ BCChange(key,[value description]); })];
}
- (void)number:(NSString *)title info:(NSString *)info key:(NSString *)key {
    NSView *row = [self row:title info:info key:key width:85];
    BCField(row,76,[BCPref(key) description],title,^(NSString *s){ BCChange(key,s); });
}
- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [self cancelRecording];
    BCEndPractice();
    BCSetupClosed();
    if (self.keyHandler) { [NSEvent removeMonitor:self.keyHandler]; self.keyHandler = nil; }
    dispatch_async(dispatch_get_main_queue(),^{ BCUpdatePanels(); });
}
- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    if ([self.pane isEqual:@"setup"] && self.tutorial == 1 && !BCPracticing()) [self go:self.pane highlight:nil];
}
- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    [self cancelRecording];
    BCEndPractice();
}
@end

BOOL BCIsShowingSettings(void) { return preferences.window.visible; }
void BCRefreshSettings(void) { [preferences refresh]; }
void BCToggleTiling(void) {
    if ([BCState[@"agent"][@"automatic"] boolValue]) BCCommand(@"pause");
    else if (![BCState[@"agent"][@"accessibility"] boolValue] || [BCState[@"setup"][@"pending"] boolValue]) BCShowSettings(@"setup",nil);
    else BCCommand(@"resume");
}
NSView *BCSettingsView(NSString *pane) {
    preferences = [BCPreferences new];
    NSView *v = [preferences compose:pane height:BCHeight];
    if ([pane isEqual:@"updates"]) {
        [preferences.doc scrollPoint:NSMakePoint(0,NSHeight(preferences.doc.bounds)-NSHeight(preferences.scroll.bounds))];
    }
    return v;
}
void BCShowSettings(NSString *pane, NSString *highlight) {
    if (!BCState) return;
    if (!preferences) preferences = [BCPreferences new];
    if (!preferences.window) {
        CGFloat height = MIN(BCHeight,MAX(510,NSHeight(NSScreen.mainScreen.visibleFrame)-34));
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,BCWidth,height)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        w.titlebarAppearsTransparent = YES;
        w.animationBehavior = NSWindowAnimationBehaviorNone;
        w.titleVisibility = NSWindowTitleHidden;
        w.title = @"bloodcirculation";
        w.delegate = preferences;
        w.releasedWhenClosed = NO;
        w.movableByWindowBackground = YES;
        [w center];
        [w setFrameAutosaveName:@"bloodcirculation preferences"];
        preferences.window = w;
    }
    if (!preferences.keyHandler) preferences.keyHandler = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *e) {
            if (!BCRecording() && !BCPracticing()) return e;
            NSEventModifierFlags f = e.modifierFlags;
            unsigned mask = ((f & NSEventModifierFlagOption) ? 1 : 0) | ((f & NSEventModifierFlagShift) ? 2 : 0) |
                            ((f & NSEventModifierFlagControl) ? 4 : 0) | ((f & NSEventModifierFlagCommand) ? 8 : 0);
            if (BCPracticing()) return BCPracticeKey(e.keyCode,mask) ? nil : e;
            BCRecordKey(e.keyCode,mask);
            return nil;
        }];
    if (!preferences.window.attachedSheet) [preferences go:pane ?: @"general" highlight:highlight];
    [NSApp activate];
    [preferences.window makeKeyAndOrderFront:nil];
    BCUpdatePanels();
}
