// The switcher only holds transient keyboard selection and hit rectangles.
// The Blood worker resolves slots, validates moves and changes residency.
#import "Interface.h"

static BOOL active, expanded, filtered;
static NSUInteger epoch;
static NSPanel *panel;
static NSArray *windows, *apps, *desks;
static NSNumber *selected, *desk;
static NSString *appKey;
static NSInteger layer;
static NSMutableArray<NSString *> *appHistory;
static NSArray *runningApps;

static NSColor *white(CGFloat alpha) { return [NSColor colorWithWhite:1 alpha:alpha]; }
static NSColor *tint(CGFloat alpha) { return [NSColor colorWithSRGBRed:1 green:.38 blue:.43 alpha:alpha]; }
static NSUInteger step(NSArray *list, id current, NSInteger amount) {
    NSInteger i = [list indexOfObject:current ?: NSNull.null];
    if (i == NSNotFound || !list.count) return 0;
    return (i + amount + list.count) % list.count;
}
static NSString *bundleFor(NSNumber *slot) { return BCString(BCClient(slot)[@"bundle"]); }
static NSArray *slotsFor(NSString *bundle) {
    NSMutableArray *slots = [NSMutableArray array];
    for (NSNumber *slot in windows) if ([bundleFor(slot) isEqual:bundle]) [slots addObject:slot];
    return slots;
}
static NSArray *deskSlots(NSNumber *key) {
    NSMutableArray *slots = [NSMutableArray array];
    for (NSNumber *slot in BCCard(key)[@"slots"]) if ([windows containsObject:slot]) [slots addObject:slot];
    return slots;
}
static void chooseWindow(NSNumber *slot) {
    selected = slot;
    appKey = bundleFor(slot);
    desk = BCClient(slot)[@"desk"] ?: BCState[@"active"];
}
static void chooseDesk(NSNumber *key) {
    desk = key;
    selected = nil;
    appKey = nil;
    layer = 1;
}
static void chooseApp(NSString *bundle) {
    chooseWindow(slotsFor(bundle).firstObject);
    appKey = bundle;
    layer = 0;
}

void BCRecentApplication(NSRunningApplication *app) {
    NSString *key = app.bundleIdentifier;
    if (BCScene || !key.length || app.processIdentifier == getpid() || app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    if (!appHistory) appHistory = [NSMutableArray array];
    [appHistory removeObject:key];
    [appHistory insertObject:key atIndex:0];
    if (appHistory.count > 160) [appHistory removeLastObject];
}

static void collect(void) {
    NSMutableArray *all = [NSMutableArray array], *keys = [NSMutableArray array], *cards = [NSMutableArray array];
    for (BCDict c in BCState[@"cards"]) {
        if (!filtered || [c[@"id"] isEqual:BCState[@"active"]]) [cards addObject:c[@"id"]];
    }
    for (NSNumber *slot in BCState[@"mru"]) if (BCClient(slot)) [all addObject:slot];
    for (BCDict client in BCState[@"clients"]) if (![all containsObject:client[@"slot"]]) [all addObject:client[@"slot"]];
    if (filtered) [all filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSNumber *slot, NSDictionary *bindings) {
        (void)bindings;
        return [BCCard(BCState[@"active"])[@"slots"] containsObject:slot];
    }]];
    for (NSNumber *slot in all) {
        NSString *b = bundleFor(slot);
        if (b.length && ![keys containsObject:b]) [keys addObject:b];
    }
    if (!BCScene && !filtered) {
        NSMutableArray *other = [NSMutableArray array];
        for (NSRunningApplication *app in runningApps) {
            if (app.activationPolicy != NSApplicationActivationPolicyRegular || app.processIdentifier == getpid() ||
                app.terminated || !app.bundleIdentifier.length || [keys containsObject:app.bundleIdentifier]) continue;
            if (![other containsObject:app.bundleIdentifier]) [other addObject:app.bundleIdentifier];
        }
        for (NSString *bundle in appHistory) if ([other containsObject:bundle]) {
            [keys addObject:bundle];
            [other removeObject:bundle];
        }
        [keys addObjectsFromArray:other];
    }
    windows = all; desks = cards; apps = keys;
}

static NSRunningApplication *application(NSString *bundle, NSNumber *slot) {
    if (BCScene) return nil;
    BCDict key = BCClient(slot)[@"window"][@"app"];
    if (key && !BCMatches(key)) return nil;
    for (NSRunningApplication *app in runningApps) {
        if (!app.terminated && [app.bundleIdentifier isEqual:bundle] && app.processIdentifier != getpid() &&
            (!key || app.processIdentifier == [key[@"pid"] intValue])) return app;
    }
    return nil;
}
static void closeSwitcher(BOOL commit) {
    if (!active) return;
    ++epoch;
    active = NO; expanded = NO;
    [panel orderOut:nil];
    if (commit && !BCScene) {
        if (selected && BCClient(selected)) BCGesture(@"visit",selected,nil,nil);
        else if (appKey.length) {
            NSRunningApplication *other = application(appKey,nil);
            if (other) { [other unhide]; [other activateWithOptions:0]; }
        } else if (desk) BCGesture(@"select",nil,desk,nil);
    }
    windows = apps = desks = runningApps = nil;
    appKey = nil; desk = selected = nil;
    BCUpdatePanels();
}
BOOL BCSwitchActive(void) { return active; }

static void showSwitcher(void) {
    if (!active || BCScene) return;
    BOOL show = !expanded;
    expanded = YES;
    NSView *v = BCSwitcherView();
    if (!v) { closeSwitcher(NO); return; }
    NSRect area = BCScreenArea(BCState[@"display"]);
    if (!panel) {
        panel = BCPanel(YES);
        panel.level = NSPopUpMenuWindowLevel;
    }
    if (show) {
        BCShowOverlay(nil);
        BCUpdatePanels();
        panel.alphaValue = .15;
    }
    BCPlace(panel,v,NSMakePoint(NSMidX(area),NSMidY(area)),area);
    if (show) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){
        context.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? .065 : .12;
        panel.animator.alphaValue = 1;
    } completionHandler:nil];
}

void BCUpdateSwitcher(void) {
    if (!active) return;
    if (![BCState[@"agent"][@"automatic"] boolValue] || ![BCState[@"labs"][@"command_tab"] boolValue]) {
        closeSwitcher(NO);
        return;
    }
    collect();
    if ((selected && ![windows containsObject:selected]) || (appKey.length && ![apps containsObject:appKey]))
        chooseWindow(windows.firstObject);
    if (expanded) showSwitcher();
}

void BCSwitchKey(NSString *key) {
    if ([key isEqual:@"cancel"] || [key isEqual:@"release"]) { closeSwitcher([key isEqual:@"release"]); return; }
    BOOL next = [key isEqual:@"next"], previous = [key isEqual:@"previous"];
    if (!active) {
        if ((!next && !previous) || BCScene || BCSleeping || BCOverview || BCRecording()) return;
        filtered = NO;
        runningApps = NSWorkspace.sharedWorkspace.runningApplications;
        collect();
        if (!apps.count && !windows.count) return;
        active = YES; expanded = NO; layer = 0;
        if (windows.count > 1) chooseWindow(windows[step(windows,BCState[@"focused"],next ? 1 : -1)]);
        else if (apps.count) chooseApp(apps[step(apps,apps.firstObject,next ? 1 : -1)]);
        else chooseWindow(windows.firstObject);
        NSUInteger ticket = ++epoch;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            if (ticket == epoch && active && !expanded) showSwitcher();
        });
        return;
    }
    if (next || previous) {
        if (apps.count) chooseApp(apps[step(apps,appKey,next ? 1 : -1)]);
    } else if ([key hasPrefix:@"window-"]) {
        NSArray *slots = slotsFor(appKey);
        if (slots.count) { chooseWindow(slots[step(slots,selected,[key isEqual:@"window-next"] ? 1 : -1)]); layer = 2; }
    } else if ([key isEqual:@"left"] || [key isEqual:@"right"]) {
        if (desks.count) chooseDesk(desks[step(desks,desk,[key isEqual:@"right"] ? 1 : -1)]);
    } else if ([key isEqual:@"down"] || [key isEqual:@"up"]) {
        BOOL down = [key isEqual:@"down"];
        NSArray *slots = deskSlots(desk);
        if (down && !layer) chooseDesk(desk);
        else if (!down && layer == 1) {
            if (apps.count) chooseApp(apps.firstObject);
            else layer = 0;
        } else if (slots.count) {
            if (!down && [selected isEqual:slots.firstObject]) chooseDesk(desk);
            else { chooseWindow(slots[step(slots,selected,down ? 1 : -1)]); layer = 2; }
        }
    } else if ([key isEqual:@"filter"]) {
        filtered = !filtered;
        collect();
        if (windows.count) chooseWindow(windows.firstObject); else chooseDesk(BCState[@"active"]);
    } else if ([key isEqual:@"bring"] && selected) {
        BCGesture(@"bring",selected,BCState[@"active"],nil);
        closeSwitcher(NO); return;
    } else if ([key isEqual:@"float"] && [BCClient(selected)[@"shown"] boolValue]) {
        BCGesture(@"toggle",selected,nil,@"float");
    } else if ([key isEqual:@"quit"] || [key isEqual:@"hide"]) {
        NSRunningApplication *target = application(appKey,selected);
        if (target) {
            if ([key isEqual:@"quit"]) [target terminate]; else [target hide];
            if (apps.count > 1) chooseApp(apps[step(apps,appKey,1)]);
            else { closeSwitcher(NO); return; }
        }
    } else if (key.integerValue >= 1 && key.integerValue <= 9) {
        if (filtered) { filtered = NO; collect(); }
        BCDict hit;
        for (BCDict c in BCState[@"cards"]) if ([c[@"name"] isEqual:key]) {
            if (!hit || [c[@"display"] isEqual:BCState[@"display"]]) hit = c;
        }
        if (hit) chooseDesk(hit[@"id"]);
    }
    showSwitcher();
}

@interface BCDeskBoard : BCFlipped
@property NSArray *appRects, *deskRects, *orbRects;
@property BCDict pressed, drop;
@property NSPoint start, point;
@property BOOL moving;
@end
@implementation BCDeskBoard
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (BCDict)hit:(NSPoint)p dropping:(BOOL)dropping {
    for (BCDict orb in self.orbRects) if (NSPointInRect(p,[orb[@"rect"] rectValue])) return orb;
    for (BCDict item in self.deskRects) if (NSPointInRect(p,[item[@"rect"] rectValue])) {
        if (!dropping) for (BCDict tile in item[@"tiles"]) if (NSPointInRect(p,[tile[@"rect"] rectValue])) return tile;
        return item;
    }
    if (!dropping) for (BCDict app in self.appRects) if (NSPointInRect(p,[app[@"rect"] rectValue])) return app;
    return nil;
}
- (void)mouseDown:(NSEvent *)event {
    self.start = [self convertPoint:event.locationInWindow fromView:nil];
    self.pressed = [self hit:self.start dropping:NO];
}
- (void)mouseDragged:(NSEvent *)event {
    if (![self.pressed[@"slot"] unsignedLongLongValue]) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (hypot(p.x-self.start.x,p.y-self.start.y) < 5 && !self.moving) return;
    self.moving = YES; self.point = p;
    self.drop = [self hit:p dropping:YES];
    self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)event {
    if (!active) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    BCDict hit = [self hit:p dropping:self.moving];
    if (self.moving) {
        NSNumber *slot = self.pressed[@"slot"];
        if (hit[@"desk"] && slot) BCGesture(@"place",slot,hit[@"desk"],hit[@"orb"] ? @"float" : @"tile");
        closeSwitcher(NO); return;
    }
    if ([hit[@"slot"] unsignedLongLongValue]) chooseWindow(hit[@"slot"]);
    else if (hit[@"bundle"]) chooseApp(hit[@"bundle"]);
    else if (hit[@"desk"]) chooseDesk(hit[@"desk"]);
    else { closeSwitcher(NO); return; }
    closeSwitcher(YES);
}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BCFill(self.bounds,26,[NSColor colorWithSRGBRed:.095 green:.092 blue:.118 alpha:.965]);
    BCOutline(NSInsetRect(self.bounds,.5,.5),26,1,white(.17));
    CGFloat width = NSWidth(self.bounds);
    for (BCDict app in self.appRects) {
        NSRect r = [app[@"rect"] rectValue];
        if ([appKey isEqual:app[@"bundle"]]) BCFill(r,14,layer ? white(.14) : tint(.35));
        BCDrawIcon(BCIcon(app[@"bundle"]),NSInsetRect(r,5,5));
    }
    NSString *name = appKey.length ? BCAppName(appKey) : [NSString stringWithFormat:@"Workspace %@",BCCard(desk)[@"name"] ?: @""];
    if (filtered) name = [name stringByAppendingString:@"   ·   Current workspace"];
    BCDrawText(name,NSMakeRect(18,79,width-36,22),14,NSFontWeightSemibold,white(1),NSTextAlignmentCenter);
    for (BCDict item in self.deskRects) {
        NSRect r = [item[@"rect"] rectValue];
        BCDict card = BCCard(item[@"desk"]);
        BOOL current = [desk isEqual:item[@"desk"]], dropHere = self.drop == item;
        BCFill(r,13,dropHere ? tint(.48) : (current ? tint(.19) : white(.055)));
        if (current || dropHere) BCOutline(NSInsetRect(r,1,1),13,1.5,tint(.9));
        NSString *label = card[@"name"];
        if ([BCState[@"screens"] count] > 1)
            label = [NSString stringWithFormat:@"%@  ·  D%lu",label,[card[@"display"] unsignedIntegerValue]+1];
        BCDrawText(label,NSMakeRect(NSMinX(r)+9,NSMinY(r)+3,NSWidth(r)-16,21),12,NSFontWeightSemibold,
                   current ? tint(1) : white(.78),NSTextAlignmentLeft);
        if ([card[@"visible"] boolValue]) BCFill(NSMakeRect(NSMaxX(r)-16,NSMinY(r)+11,5,5),2.5,tint(.95));
        if ([item[@"tiles"] count]) BCDrawMiniTiles(item[@"tiles"],selected);
        else BCDrawText(@"+",NSMakeRect(NSMinX(r),NSMinY(r)+17,NSWidth(r),NSHeight(r)-20),21,NSFontWeightRegular,white(.35),NSTextAlignmentCenter);
    }
    for (BCDict orb in self.orbRects) {
        NSRect r = [orb[@"rect"] rectValue];
        BCFill(r,NSWidth(r)/2,self.drop == orb || [selected isEqual:orb[@"slot"]] ? tint(.7) : white(.16));
        if (orb[@"slot"]) BCDrawIcon(BCIcon(bundleFor(orb[@"slot"])),NSInsetRect(r,1,1));
        else BCDrawText(@"◇",r,13,NSFontWeightMedium,white(.75),NSTextAlignmentCenter);
    }
    NSString *legend = @"⇥  Apps       ← →  Workspaces       ↓  Windows       M  Bring here       F  Float       D  Filter";
    BCDrawText(legend,NSMakeRect(16,NSHeight(self.bounds)-35,width-32,20),11,NSFontWeightMedium,white(.65),NSTextAlignmentCenter);
    if (self.moving) BCDrawIcon(BCIcon(bundleFor(self.pressed[@"slot"])),NSMakeRect(self.point.x-22,self.point.y-22,44,44));
}
@end

NSView *BCSwitcherView(void) {
    if (BCScene) { collect(); chooseWindow(windows.count > 1 ? windows[1] : windows.firstObject); }
    if (!apps.count && !desks.count) return nil;
    NSRect area = BCScreenArea(BCState[@"display"]);
    CGFloat width = MIN(MAX(320,NSWidth(area)-48),MIN(1120,MAX(620,MIN(7,desks.count)*139+32)));
    NSUInteger maxApps = MAX(1,floor((width-30)/60));
    NSUInteger count = MIN(apps.count,maxApps), current = appKey ? [apps indexOfObject:appKey] : 0;
    if (current == NSNotFound) current = 0;
    NSUInteger start = MIN(apps.count-count,current > count/2 ? current-count/2 : 0);
    NSMutableArray *appRects = [NSMutableArray array], *deskRects = [NSMutableArray array], *orbs = [NSMutableArray array];
    for (NSUInteger i=0;i<count;++i) {
        NSString *name = apps[i+start];
        NSRect r = NSMakeRect((width-count*60)/2+60*i+2,17,56,56);
        [appRects addObject:@{@"rect":[NSValue valueWithRect:r],@"bundle":name,@"slot":slotsFor(name).firstObject ?: @0}];
    }
    NSUInteger cols = MAX(1,MIN(desks.count,floor((width-24)/124)));
    CGFloat cellWidth = MIN(160,floor((width-24)/cols));
    NSUInteger rows = MAX(1,(desks.count+cols-1)/cols);
    CGFloat cellHeight = MIN(122,MAX(72,floor((NSHeight(area)-208)/rows)));
    NSUInteger maxRows = MAX(1,floor((NSHeight(area)-200)/cellHeight));
    NSUInteger row = [desks containsObject:desk ?: @0] ? [desks indexOfObject:desk]/cols : 0;
    NSUInteger first = row < maxRows ? 0 : row-maxRows+1;
    rows = MIN(rows,maxRows);
    for (NSUInteger n=0;n<rows*cols && n+first*cols<desks.count;++n) {
        NSNumber *key = desks[n+first*cols];
        BCDict card = BCCard(key);
        NSUInteger columns = MIN(cols,desks.count-(first+n/cols)*cols);
        CGFloat x = (width-cellWidth*columns)/2+(n%cols)*cellWidth, y = 110+(n/cols)*cellHeight;
        NSRect r = NSMakeRect(x+4,y+3,cellWidth-8,cellHeight-8);
        NSArray *tiles = BCMiniTiles(card,NSMakeRect(x+11,y+28,cellWidth-22,cellHeight-41));
        [deskRects addObject:@{@"rect":[NSValue valueWithRect:r],@"desk":key,@"tiles":tiles}];
        NSUInteger offset = 0;
        for (NSNumber *slot in deskSlots(key)) {
            if ([BCClient(slot)[@"mode"] isEqual:@"tile"]) continue;
            if (offset >= floor((cellWidth-24)/21)) break;
            NSRect orb = NSMakeRect(NSMaxX(r)-26-offset*21,NSMaxY(r)-19,21,21);
            [orbs addObject:@{@"slot":slot,@"orb":@YES,@"desk":key,@"rect":[NSValue valueWithRect:orb]}];
            ++offset;
        }
        if (!offset) [orbs addObject:@{@"orb":@YES,@"desk":key,
            @"rect":[NSValue valueWithRect:NSMakeRect(NSMaxX(r)-24,NSMaxY(r)-17,19,19)]}];
    }
    BCDeskBoard *view = [[BCDeskBoard alloc] initWithFrame:NSMakeRect(0,0,width,155+rows*cellHeight)];
    view.appRects = appRects; view.deskRects = deskRects; view.orbRects = orbs;
    return view;
}
