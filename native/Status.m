#import "Interface.h"

static NSStatusItem *status;
static NSArray *lastGlyphs;

static NSImage *workspaceIcons(NSArray *slots) {
    if (!slots.count) return nil;
    NSMutableArray *icons = [NSMutableArray array];
    for (NSNumber *slot in slots) {
        NSImage *image = BCIcon(BCClient(slot)[@"bundle"]);
        if (image) [icons addObject:image];
        if (icons.count == 6) break;
    }
    return [NSImage imageWithSize:NSMakeSize(5+16*icons.count,20) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        for (NSUInteger i=0;i<icons.count;++i) BCDrawIcon(icons[i],NSMakeRect(i*16,0,20,20));
        return YES;
    }];
}

static void fillStatusMenu(NSMenu *menu) {
    [menu removeAllItems];
    BCDict agent = BCState[@"agent"];
    BOOL automatic = [agent[@"automatic"] boolValue];
    NSString *problem = BCString(agent[@"last_error"]);
    if (problem.length) BCItem(menu,problem,nil,nil);
    if (![agent[@"accessibility"] boolValue])
        BCItem(menu,@"Setup Tour…",nil,^{ BCShowSettings(@"setup",nil); });
    if ([BCState[@"secure_input"] boolValue]) {
        BCItem(menu,@"Secure Input is blocking shortcuts",nil,^{ BCSecureInputNotice(); });
        BCItem(menu,@"Change Shortcut Modifier…",nil,^{ BCShowSettings(@"shortcuts",@"modifier"); });
    }
    if (automatic) {
        NSArray *screens = BCState[@"screens"];
        for (NSUInteger i=0;i<screens.count;++i) {
            NSArray *cards = BCCards(@(i),YES);
            if (!cards.count) continue;
            if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
            [menu addItem:[NSMenuItem sectionHeaderWithTitle:BCString(screens[i][@"display"][@"name"])]];
            BOOL activeEmpty = NO;
            for (BCDict c in cards) if ([c[@"visible"] boolValue]) activeEmpty = ![c[@"occupied"] boolValue];
            for (BCDict c in cards) {
                if (activeEmpty && ![c[@"occupied"] boolValue] && ![c[@"visible"] boolValue]) continue;
                NSNumber *desk = c[@"id"];
                NSString *hint = BCHint([@"switch " stringByAppendingString:c[@"name"]]);
                NSString *title = [NSString stringWithFormat:@"Workspace %@%@   %@",c[@"name"],
                    [c[@"slots"] count] ? @"" : @"  ·  Empty",hint];
                NSMenuItem *item = BCItem(menu,title,nil,^{ BCGesture(@"select",nil,desk,nil); });
                item.image = workspaceIcons(c[@"slots"]);
                item.state = [c[@"visible"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
            }
        }
    }
    if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *mode = BCItem(menu,automatic ? @"Pause Tiling" : @"Resume Tiling",nil,^{ BCToggleTiling(); });
    if ([BCState[@"status"][@"busy"] boolValue]) { mode.title = @"Restoring Windows…"; mode.enabled = NO; }
    BOOL hud = [agent[@"hud"] boolValue];
    BCItem(menu,@"Workspace HUD",nil,^{ BCEdit(@"config",@[@"set",@"hud",hud ? @"false" : @"true"]); }).state = hud;
    NSString *login = agent[@"launch_at_login"];
    NSString *title = [login isEqual:@"requires-approval"] ? @"Launch at Login (Approval Required…)" : @"Launch at Login";
    NSMenuItem *start = BCItem(menu,title,nil,^{ BCCommand(@"toggle-launch-at-login"); });
    start.enabled = ![login isEqual:@"unavailable"];
    start.state = [login isEqual:@"enabled"];
    [menu addItem:NSMenuItem.separatorItem];
    BCItem(menu,@"Settings…",@",",^{ BCShowSettings(@"general",nil); });
    BCItem(menu,@"Check for Updates…",nil,^{ BCCommand(@"check-for-updates"); });
    [menu addItem:NSMenuItem.separatorItem];
    BCItem(menu,@"Quit bloodcirculation",@"q",^{ [NSApp terminate:nil]; });
}

@interface BCStatusDelegate : NSObject <NSMenuDelegate>
@end
@implementation BCStatusDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu { fillStatusMenu(menu); }
@end

void BCUpdateStatus(void) {
    NSString *style = BCState[@"prefs"][@"menu_bar_icon"];
    if ([style isEqual:@"off"]) {
        if (status) [NSStatusBar.systemStatusBar removeStatusItem:status];
        status = nil; lastGlyphs = nil;
        return;
    }
    if (!status) {
        status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        static BCStatusDelegate *delegate;
        delegate = [BCStatusDelegate new];
        NSMenu *menu = [NSMenu new];
        menu.autoenablesItems = NO;
        menu.delegate = delegate;
        status.menu = menu;
        [status.button setAccessibilityLabel:@"bloodcirculation"];
    }
    BCDict agent = BCState[@"agent"];
    NSString *message = BCString(agent[@"last_error"]);
    BOOL error = message.length || [BCState[@"secure_input"] boolValue];
    BOOL automatic = [agent[@"automatic"] boolValue];
    status.button.toolTip = message.length ? message : [NSString stringWithFormat:@"bloodcirculation · %@",BCState[@"status"][@"mode"]];
    NSMutableArray *cards = [NSMutableArray array];
    if (automatic) for (BCDict c in BCState[@"cards"]) {
        if (![c[@"visible"] boolValue]) continue;
        if ([style isEqual:@"compact"] && ![c[@"display"] isEqual:BCState[@"display"]]) continue;
        [cards addObject:c];
    }
    NSArray *glyphs = @[cards,BCB(error),BCB(automatic)];
    if ([glyphs isEqual:lastGlyphs]) return;
    lastGlyphs = glyphs;
    CGFloat width = cards.count ? cards.count * 39 - 4 : 17;
    if (error) width += 14;
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(width,18) flipped:YES drawingHandler:^BOOL(NSRect bounds){
        if (!cards.count) BCDrawIcon(BCSymbol(automatic ? @"rectangle.split.2x1" : @"pause.circle",14),NSMakeRect(0,1,16,16));
        for (NSUInteger i=0;i<cards.count;++i) {
            BCDict c = cards[i];
            BCLayoutGlyph(c,NSMakeRect(i*39,2.5,17,13),NSColor.blackColor);
            BCDrawText(c[@"name"],NSMakeRect(i*39+19,0,16,18),12,NSFontWeightSemibold,NSColor.blackColor,NSTextAlignmentCenter);
        }
        if (error) BCDrawIcon(BCSymbol(@"exclamationmark.circle.fill",12),NSMakeRect(NSMaxX(bounds)-13,2,13,13));
        return YES;
    }];
    icon.template = YES;
    status.button.image = icon;
}
