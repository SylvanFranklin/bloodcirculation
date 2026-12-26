#import "Settings.h"

static __weak BCPreferences *tourOwner;
static BOOL practice, previewRequested, demoFloat, demoFull;
static unsigned demoDesk = 1;
static __weak NSView *practiceView;

BOOL BCPracticing(void) { return practice; }
void BCEndPractice(void) {
    if (!practice) return;
    practice = NO;
    BCSuspendHotkeys(NO);
}
void BCSetupClosed(void) {
    if (!tourOwner) return;
    previewRequested = NO;
    if ([BCState[@"setup"][@"pending"] boolValue] || BCString(BCState[@"setup"][@"stage"]).length) BCEdit(@"setup",@[@"close"]);
    tourOwner = nil;
}
static void stage(BCPreferences *owner, NSInteger page) {
    if (page != 1) BCEndPractice();
    owner.tutorial = page;
    previewRequested = NO;
    [owner go:@"setup" highlight:nil];
}
static void practiceAction(NSString *command) {
    if ([command isEqual:@"switch 1"]) demoDesk = 1;
    if ([command isEqual:@"switch 2"]) demoDesk = 2;
    if ([command isEqual:@"float"]) { demoFloat = !demoFloat; demoFull = NO; }
    if ([command isEqual:@"fullscreen"]) { demoFull = !demoFull; demoFloat = NO; }
    practiceView.needsDisplay = YES;
}
BOOL BCPracticeKey(unsigned short code, unsigned mask) {
    if (!practice) return NO;
    if (code == kVK_Escape) { stage(tourOwner,0); return YES; }
    for (BCDict entry in BCState[@"bindings"]) {
        if ([entry[@"chord"][@"mods"] unsignedIntValue] != mask ||
            ![entry[@"chord"][@"key"] isEqual:BCRecordedKey(code)]) continue;
        practiceAction(entry[@"command"]);
        return YES;
    }
    return NO;
}
@interface BCLesson : BCFlipped
@end
@implementation BCLesson
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BCFill(self.bounds,16,[NSColor colorWithSRGBRed:.14 green:.13 blue:.17 alpha:1]);
    CGFloat width = NSWidth(self.bounds);
    NSArray *apps = demoDesk == 1 ? @[@"com.apple.Safari",@"com.apple.finder"] : @[@"com.apple.Terminal",@"com.apple.Notes"];
    for (int i=0;i<2;++i) {
        NSRect r = NSMakeRect(15+i*(width/2-10),15,width/2-20,NSHeight(self.bounds)-65);
        if (demoFull || (demoFloat && !i)) r.size.width = width-30;
        else if (demoFloat && i) r = NSInsetRect(self.bounds,150,53);
        NSColor *color = [NSColor colorWithWhite:i ? .98 : .9 alpha:.97];
        BCFill(r,10,color);
        for (int j=0;j<3;++j) BCFill(NSMakeRect(NSMinX(r)+10+j*10,NSMinY(r)+9,6,6),3,
            @[NSColor.systemRedColor,NSColor.systemOrangeColor,NSColor.systemGreenColor][j]);
        BCDrawIcon(BCIcon(apps[i]),NSMakeRect(NSMidX(r)-25,NSMidY(r)-25,50,50));
    }
    NSString *message = [NSString stringWithFormat:@"Workspace %u  ·  %@",demoDesk,demoFull ? @"Fullscreen" : (demoFloat ? @"Floating" : @"Tiled")];
    BCDrawText(message,NSMakeRect(0,NSHeight(self.bounds)-42,width,32),13,NSFontWeightMedium,NSColor.whiteColor,NSTextAlignmentCenter);
}
@end

@interface BCSetupMap : BCFlipped
@property NSArray *cards, *icons;
@property BCDict pressed, hovered;
@property NSPoint start, cursor;
@property BOOL dragging;
@end
@implementation BCSetupMap
- (BCDict)itemAt:(NSPoint)point in:(NSArray *)items {
    for (BCDict item in items) if (NSPointInRect(point,[item[@"rect"] rectValue])) return item;
    return nil;
}
- (void)mouseDown:(NSEvent *)event {
    self.start = [self convertPoint:event.locationInWindow fromView:nil];
    self.pressed = [self itemAt:self.start in:self.icons];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!self.pressed || !self.pressed[@"desk"]) return;
    self.cursor = [self convertPoint:event.locationInWindow fromView:nil];
    if (hypot(self.cursor.x-self.start.x,self.cursor.y-self.start.y) < 4 && !self.dragging) return;
    self.dragging = YES;
    self.hovered = [self itemAt:self.cursor in:self.cards];
    self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)event {
    if (!self.pressed) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSString *bundle = self.pressed[@"bundle"];
    NSNumber *source = self.pressed[@"desk"];
    if (!source || (event.modifierFlags & NSEventModifierFlagOption)) BCEdit(@"setup",@[@"float",bundle]);
    else if (self.cards.count) {
        NSNumber *target = nil;
        if (self.dragging) target = [self itemAt:point in:self.cards][@"desk"];
        else {
            for (NSUInteger i=0;i<self.cards.count;++i) if ([source isEqual:self.cards[i][@"desk"]])
                target = self.cards[(i+1)%self.cards.count][@"desk"];
        }
        if (target && ![target isEqual:source]) BCPost(BC_SETTINGS,BCJSON(@{@"group":@"setup",
            @"args":@[@"shift",source.stringValue,target.stringValue],@"index":self.pressed[@"index"]}));
    }
    self.pressed = nil; self.dragging = NO; self.hovered = nil; self.needsDisplay = YES;
}
- (void)rightMouseDown:(NSEvent *)event {
    BCDict icon = [self itemAt:[self convertPoint:event.locationInWindow fromView:nil] in:self.icons];
    if (icon) BCEdit(@"setup",@[@"float",icon[@"bundle"]]);
}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    for (BCDict entry in self.cards) {
        NSRect r = [entry[@"rect"] rectValue];
        BCFill(r,13,NSColor.controlBackgroundColor);
        if (self.hovered == entry) BCOutline(NSInsetRect(r,1,1),12,2,BCAccent());
        BCDrawText(entry[@"label"],NSMakeRect(NSMinX(r)+10,NSMinY(r)+6,NSWidth(r)-20,21),
            12,NSFontWeightSemibold,BCAccent(),NSTextAlignmentLeft);
        if (![entry[@"count"] integerValue]) BCDrawText(@"Empty",NSMakeRect(NSMinX(r),NSMinY(r)+34,NSWidth(r),33),
            12,NSFontWeightRegular,NSColor.secondaryLabelColor,NSTextAlignmentCenter);
    }
    for (BCDict app in self.icons) BCDrawIcon(BCIcon(app[@"bundle"]),[app[@"rect"] rectValue]);
    if (self.dragging) BCDrawIcon(BCIcon(self.pressed[@"bundle"]),NSMakeRect(self.cursor.x-23,self.cursor.y-23,46,46));
}
@end

static BCSetupMap *map(BCDict plan) {
    NSMutableArray *cards = [NSMutableArray array], *icons = [NSMutableArray array];
    NSUInteger count = [plan[@"cards"] count], cols = count % 3 == 0 ? 3 : 2;
    CGFloat w = floor((BCContent+10)/cols), y = 0;
    BOOL dual = NO;
    for (BCDict c in plan[@"cards"]) if ([c[@"display"] integerValue]) dual = YES;
    for (NSUInteger row=0;row<count;row+=cols) {
        for (NSUInteger col=0;col<cols && row+col<count;++col) {
            BCDict c = plan[@"cards"][row+col];
            NSRect frame = NSMakeRect(w*col,y,w-10,82);
            NSString *name = [NSString stringWithFormat:@"Workspace %@%@",c[@"name"],dual ?
                ([c[@"display"] integerValue] ? @"  ·  Secondary" : @"  ·  Main") : @""];
            NSArray *tiles = c[@"tiles"];
            [cards addObject:@{@"rect":[NSValue valueWithRect:frame],@"label":name,@"desk":c[@"desk"],@"count":@(tiles.count)}];
            CGFloat size = MIN(44,(NSWidth(frame)-20)/MAX(1,tiles.count));
            for (NSUInteger i=0;i<tiles.count;++i) {
                NSRect rect = NSMakeRect(NSMidX(frame)+(i-tiles.count/2.0)*size,NSMidY(frame)+10-size/2,size,size);
                [icons addObject:@{@"rect":[NSValue valueWithRect:rect],@"desk":c[@"desk"],@"index":@(i),@"bundle":tiles[i]}];
            }
        }
        y += 92;
    }
    if ([plan[@"floating"] count]) {
        CGFloat x = 8;
        for (NSString *app in plan[@"floating"]) {
            if (x+36 > BCContent) { y += 40; x = 8; }
            NSRect rect = NSMakeRect(x,y,36,36);
            [icons addObject:@{@"rect":[NSValue valueWithRect:rect],@"bundle":app}];
            x += 40;
        }
        y += 44;
    }
    BCSetupMap *v = [[BCSetupMap alloc] initWithFrame:NSMakeRect(30,0,BCContent,MAX(1,y))];
    v.cards = cards; v.icons = icons;
    return v;
}

static void tourButton(NSView *row, NSString *title, dispatch_block_t action) {
    NSButton *button = BCButton(title,NSMakeRect(BCContent-169,NSMidY(row.bounds)-14,155,28),action);
    button.bezelColor = BCAccent();
    [row addSubview:button];
}

@implementation BCPreferences (Onboarding)
- (void)setup {
    tourOwner = self;
    __weak BCPreferences *owner = self;
    BCDict setup = BCState[@"setup"];
    BOOL granted = [BCState[@"agent"][@"accessibility"] boolValue];
    if ([setup[@"stage"] isEqual:@"started"]) {
        BCEndPractice();
        [self section:@"Your workspaces are ready" key:nil];
        NSView *row = [self row:@"Automatic tiling is on" info:@"You can change these choices any time in Settings." key:nil width:164];
        tourButton(row,@"Done",^{ BCEdit(@"setup",@[@"finish"]); [owner.window performClose:nil]; });
        if ([setup[@"undoable"] boolValue]) {
            row = [self row:@"Undo this arrangement" info:@"Pause tiling and restore the original window frames." key:nil width:168];
            [row addSubview:BCButton(@"Undo & restore",NSMakeRect(BCContent-166,14,152,28),^{ BCEdit(@"setup",@[@"undo"]); })];
        }
        return;
    }
    if ([setup[@"stage"] isEqual:@"undone"]) {
        [self section:@"Tiling paused" key:nil];
        [self note:@"The previous arrangement was undone. You can resume tiling from the menu bar."];
    }
    if ([setup[@"stage"] isEqual:@"arrange"] && ![setup[@"ready"] boolValue] && granted) self.tutorial = 2;
    if (!self.tutorial || !granted) {
        [self section:@"1   Allow window management" key:nil];
        NSView *row = [self row:granted ? @"Accessibility granted" : @"Enable Accessibility"
            info:granted ? @"bloodcirculation can read and place windows." : @"Grant access in Privacy & Security, then come back here."
            key:nil width:166];
        if (!granted) tourButton(row,@"Open Settings…",^{ BCCommand(@"open-accessibility"); });
        else {
            NSImageView *image = [NSImageView imageViewWithImage:BCSymbol(@"checkmark.circle.fill",19)];
            image.frame = NSMakeRect(BCContent-44,15,24,24); image.contentTintColor = NSColor.systemGreenColor;
            [row addSubview:image];
        }
        [self note:@"Accessibility lets bloodcirculation move, resize and focus windows. Window titles and document paths used for relaunch matching stay on this Mac."];
        [self section:@"2   Learn the shortcuts" key:nil];
        row = [self row:@"Try a sample desktop" info:@"Switch, float and expand example windows." key:nil width:170];
        [row addSubview:BCButton(@"Practice",NSMakeRect(BCContent-163,14,149,28),^{ stage(owner,1); })];
        [self section:@"3   Decide where your apps belong" key:nil];
        row = [self row:@"Your workspaces" info:@"Review a suggested layout before applying it." key:nil width:170];
        tourButton(row,@"Preview…",^{ stage(owner,2); });
        [(NSButton *)row.subviews.lastObject setEnabled:granted];
        [self note:@"Pause or quit any other tiling manager before starting. You can undo the arrangement or skip it and use your existing rules."];
        return;
    }
    if (self.tutorial == 1) {
        [self section:@"Practice on this sample desktop" key:nil];
        if (!BCScene && !practice) { practice = YES; BCSuspendHotkeys(YES); }
        BCLesson *lesson = [[BCLesson alloc] initWithFrame:NSMakeRect(30,self.y,BCContent,192)];
        [self.doc addSubview:lesson]; self.y += 204; practiceView = lesson;
        NSArray *commands = @[@"switch 1",@"switch 2",@"float",@"fullscreen"];
        for (NSString *command in commands) {
            NSView *row = [self row:[command capitalizedString] info:nil key:nil width:165];
            NSString *hint = BCHint(command);
            [row addSubview:BCButton(hint.length ? hint : @"Try",NSMakeRect(BCContent-158,8,143,27),^{ practiceAction(command); })];
        }
        [self section:nil key:nil];
        NSView *row = [self row:@"Ready to set up your workspaces?" info:nil key:nil width:220];
        tourButton(row,@"Continue",^{ stage(owner,2); });
        return;
    }
    [self section:@"Your workspaces" key:nil];
    if (![setup[@"ready"] boolValue]) {
        if (!previewRequested) { previewRequested = YES; BCEdit(@"setup",@[@"preview"]); }
        [self note:@"Waiting for the desktop. If another window manager is active, pause it first."];
        NSView *retry = [self row:@"Refresh open apps" info:nil key:nil width:155];
        tourButton(retry,@"Retry",^{ BCEdit(@"setup",@[@"preview"]); });
        return;
    }
    BCSetupMap *plan = map(setup[@"plan"]);
    [plan setFrameOrigin:NSMakePoint(30,self.y)];
    [self.doc addSubview:plan];
    self.y += NSHeight(plan.frame);
    [self note:@"Drag an icon to a workspace or click it to move it to the next one. Right-click to float all windows of the app. Click a floating icon below the cards to tile it again."];
    NSView *row = [self row:@"Arrange once" info:@"Your saved rules stay unchanged." key:nil width:194];
    tourButton(row,@"Arrange & start",^{ BCEdit(@"setup",@[@"apply"]); });
    row = [self row:@"Use the existing configuration" info:@"Start tiling without applying the suggestion." key:nil width:154];
    [row addSubview:BCButton(@"Skip",NSMakeRect(BCContent-166,14,152,28),^{ BCEdit(@"setup",@[@"skip"]); })];
    [self section:nil key:nil];
    [self.doc addSubview:BCButton(@"Refresh",NSMakeRect(26,self.y,105,28),^{ BCEdit(@"setup",@[@"preview"]); })];
    self.y += 33;
}
@end
