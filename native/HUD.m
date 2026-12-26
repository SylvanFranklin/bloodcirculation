#import "Interface.h"

static NSColor *white(CGFloat alpha) { return [NSColor colorWithWhite:1 alpha:alpha]; }
static NSColor *red(void) { return [NSColor colorWithSRGBRed:1 green:.37 blue:.42 alpha:1]; }
static void background(NSRect bounds, CGFloat radius) {
    BCFill(bounds,radius,[NSColor colorWithSRGBRed:.105 green:.104 blue:.125 alpha:.965]);
    BCOutline(NSInsetRect(bounds,.5,.5),radius,1,white(.16));
}

NSArray *BCMiniTiles(BCDict card, NSRect area) {
    NSMutableArray *result = [NSMutableArray array];
    NSArray *layout = card[@"layout"], *slots = card[@"slots"];
    NSUInteger count = MIN(layout.count,slots.count);
    if (!count || NSIsEmptyRect(area)) return result;
    NSRect extent = NSZeroRect;
    for (BCDict rect in layout) extent = NSUnionRect(extent,BCRect(rect));
    if (NSIsEmptyRect(extent)) return result;
    CGFloat sx = NSWidth(area)/NSWidth(extent), sy = NSHeight(area)/NSHeight(extent);
    for (NSUInteger i=0;i<count;++i) {
        NSRect r = BCRect(layout[i]);
        r = NSMakeRect(NSMinX(area)+(NSMinX(r)-NSMinX(extent))*sx,NSMinY(area)+(NSMinY(r)-NSMinY(extent))*sy,
                       NSWidth(r)*sx,NSHeight(r)*sy);
        // Fullscreen layout stacks the frames. Expose every tile in the preview.
        if ([card[@"fullscreen"] boolValue] && count > 1) {
            r.size.width = NSWidth(area)/count;
            r.origin.x = NSMinX(area) + i*r.size.width;
        }
        if (NSWidth(r) < 2 || NSHeight(r) < 2) continue;
        [result addObject:@{@"slot":slots[i],@"rect":[NSValue valueWithRect:NSInsetRect(r,1,1)]}];
    }
    return result;
}

void BCDrawMiniTiles(NSArray *tiles, NSNumber *selected) {
    for (BCDict tile in tiles) {
        NSRect r = [tile[@"rect"] rectValue];
        BOOL active = [tile[@"slot"] isEqual:selected];
        BCFill(r,MIN(5,MIN(NSWidth(r),NSHeight(r))/3),active ? [red() colorWithAlphaComponent:.72] : white(.20));
        CGFloat size = MIN(38,MIN(NSWidth(r),NSHeight(r))*.86);
        if (size > 7) BCDrawIcon(BCIcon(BCClient(tile[@"slot"])[@"bundle"]),
            NSMakeRect(NSMidX(r)-size/2,NSMidY(r)-size/2,size,size));
    }
}

@interface BCHUD : BCFlipped
@property NSArray *items;
@property NSArray *icons;
@property NSNumber *highlight;
@property NSRect marker;
@end
@implementation BCHUD
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    background(self.bounds,22);
    if (!NSIsEmptyRect(self.marker)) {
        BCFill(self.marker,15,[red() colorWithAlphaComponent:.22]);
        BCOutline(NSInsetRect(self.marker,.5,.5),15,1,[red() colorWithAlphaComponent:.7]);
    }
    for (BCDict item in self.items) {
        BCDict c = item[@"card"];
        NSRect r = [item[@"rect"] rectValue];
        BOOL on = [c[@"id"] isEqual:self.highlight];
        if (on && NSIsEmptyRect(self.marker)) {
            BCFill(r,15,[red() colorWithAlphaComponent:.22]);
            BCOutline(NSInsetRect(r,.5,.5),15,1,[red() colorWithAlphaComponent:.7]);
        }
        NSString *name = [c[@"first_empty"] boolValue] && ![c[@"visible"] boolValue] && !on ? @"+" : c[@"name"];
        CGFloat w = [item[@"compact"] boolValue] || ![c[@"slots"] count] ? NSWidth(r) : 30;
        BCDrawText(name,NSMakeRect(NSMinX(r),NSMinY(r),w,NSHeight(r)),14,NSFontWeightSemibold,
                   on ? NSColor.whiteColor : white(.76),NSTextAlignmentCenter);
        BCDrawMiniTiles(item[@"tiles"],nil);
    }
    for (BCDict icon in self.icons) {
        NSRect r = [icon[@"rect"] rectValue];
        BCDrawIcon(BCIcon(BCClient(icon[@"slot"])[@"bundle"]),r);
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    for (BCDict item in self.items) if (NSPointInRect(p,[item[@"rect"] rectValue])) {
        BCGesture(@"select",nil,item[@"card"][@"id"],nil);
        return;
    }
}
- (void)rightMouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSNumber *slot = nil;
    for (BCDict item in self.items) for (BCDict t in item[@"tiles"])
        if (NSPointInRect(p,[t[@"rect"] rectValue])) slot = t[@"slot"];
    for (BCDict icon in self.icons) if (NSPointInRect(p,[icon[@"rect"] rectValue])) slot = icon[@"slot"];
    if (!slot) return;
    BCDict c = BCClient(slot);
    NSString *bundle = BCString(c[@"bundle"]);
    if (!bundle.length) return;
    NSMenu *menu = [NSMenu new];
    [menu addItem:[NSMenuItem sectionHeaderWithTitle:BCAppName(bundle)]];
    BOOL tile = [c[@"mode"] isEqual:@"tile"];
    BOOL pin = [c[@"mode"] isEqual:@"pin"];
    BCItem(menu,tile ? @"Float" : @"Tile",nil,^{
        BCEditRule(@{@"bundle_id":bundle,@"action":tile ? @"float" : @"tile"},nil);
    });
    BCItem(menu,pin ? @"Unpin" : @"Pin",nil,^{
        BCEditRule(@{@"bundle_id":bundle,@"action":pin ? @"float" : @"pin"},nil);
    });
    BCDict card = BCCard(c[@"desk"]);
    if (card) BCItem(menu,[@"Always Open on Workspace " stringByAppendingString:card[@"name"]],nil,^{
        BCEditRule(@{@"bundle_id":bundle,@"action":@"route",@"workspace":BCAddress(card)},nil);
    });
    BCItem(menu,@"Edit Rules…",nil,^{ BCShowSettings(@"rules",nil); });
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}
@end

NSView *BCHUDView(NSNumber *display, NSNumber *target) {
    NSArray *cards = BCCards(display,YES);
    if (!cards.count) return nil;
    BOOL layouts = [BCState[@"prefs"][@"hud_style"] isEqual:@"layouts"];
    NSRect screen = BCScreenArea(display);
    BOOL portrait = NSHeight(screen) > NSWidth(screen);
    CGFloat previewWidth = portrait ? 44 : 62;
    CGFloat maxWidth = MAX(120,NSWidth(screen)-44);
    CGFloat desired = 12;
    for (BCDict card in cards) desired += 42 + ([card[@"slots"] count] ? (layouts ? previewWidth : 26*MIN(4,[card[@"slots"] count])) : 0);
    BOOL compact = desired > maxWidth;
    CGFloat w = compact ? MIN(42,(maxWidth-12)/cards.count) : 0;
    CGFloat h = layouts && !compact ? (portrait ? 86 : 68) : 54;
    BCHUD *hud = [[BCHUD alloc] initWithFrame:NSMakeRect(0,0,compact ? w*cards.count+12 : desired,h)];
    CGFloat x = 6;
    NSMutableArray *items = [NSMutableArray array], *icons = [NSMutableArray array];
    for (BCDict card in cards) {
        NSArray *slots = card[@"slots"];
        if ([card[@"visible"] boolValue] && !target) target = card[@"id"];
        if (!compact) w = 42 + (slots.count ? (layouts ? previewWidth : 26*MIN(4,slots.count)) : 0);
        NSRect rect = NSMakeRect(x,6,w,h-12);
        NSArray *tiles = @[];
        if (!compact && layouts && slots.count && [card[@"layout"] count]) {
            tiles = BCMiniTiles(card,NSMakeRect(x+30,12,w-40,h-24));
            if (slots.count > [card[@"layout"] count])
                [icons addObject:@{@"slot":slots.lastObject,@"rect":[NSValue valueWithRect:NSMakeRect(x+w-29,h-32,22,22)]}];
        } else if (!compact && slots.count) {
            CGFloat count = MIN(4,slots.count);
            CGFloat size = MIN(28,(w-36)/count);
            for (NSUInteger i=0;i<count;++i) [icons addObject:@{@"slot":slots[i],
                @"rect":[NSValue valueWithRect:NSMakeRect(x+30+i*size,(h-size)/2,size,size)]}];
        }
        [items addObject:@{@"card":card,@"rect":[NSValue valueWithRect:rect],@"tiles":tiles,@"compact":BCB(compact)}];
        x += w;
    }
    hud.items = items; hud.icons = icons; hud.highlight = target;
    return hud;
}

void BCMoveMarker(NSView *view, BCDict position) {
    if (![view isKindOfClass:BCHUD.class]) return;
    BCHUD *hud = (BCHUD *)view;
    hud.highlight = position[@"desk"];
    hud.marker = NSZeroRect;
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        NSRect from = NSZeroRect, to = NSZeroRect;
        for (BCDict item in hud.items) {
            if ([item[@"card"][@"id"] isEqual:position[@"origin"]]) from = [item[@"rect"] rectValue];
            if ([item[@"card"][@"id"] isEqual:position[@"toward"]]) to = [item[@"rect"] rectValue];
        }
        if (!NSIsEmptyRect(from) && !NSIsEmptyRect(to)) {
            CGFloat t = [position[@"fraction"] doubleValue] / 10000;
            hud.marker = NSMakeRect(NSMinX(from) + (NSMinX(to)-NSMinX(from))*t, NSMinY(from),
                                    NSWidth(from) + (NSWidth(to)-NSWidth(from))*t, NSHeight(from));
        }
    }
    hud.needsDisplay = YES;
}

@interface BCWindowMenu : BCFlipped
@property NSArray *controls;
@property NSNumber *slot;
@property NSArray *displayNames;
@end
@implementation BCWindowMenu
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    background(self.bounds,22);
    BCDict c = BCClient(self.slot);
    BCDrawIcon(BCIcon(c[@"bundle"]),NSMakeRect(18,15,38,38));
    BCDrawText(BCAppName(c[@"bundle"]),NSMakeRect(64,15,280,21),16,NSFontWeightSemibold,white(1),NSTextAlignmentLeft);
    NSString *subtitle = [NSString stringWithFormat:@"Workspace %@  ·  %@",BCCard(c[@"desk"])[@"name"],
        @{@"float":@"Floating",@"pin":@"Pinned",@"tile":@"Tiled",@"scratch":@"Scratchpad"}[c[@"mode"]] ?: @""];
    BCDrawText(subtitle,NSMakeRect(64,35,265,16),11,NSFontWeightRegular,white(.66),NSTextAlignmentLeft);
    for (BCDict line in self.displayNames)
        BCDrawText(line[@"name"],[line[@"rect"] rectValue],11,NSFontWeightMedium,white(.66),NSTextAlignmentLeft);
    for (BCDict entry in self.controls) {
        NSRect r = [entry[@"rect"] rectValue];
        BOOL enabled = [entry[@"enabled"] boolValue], on = [entry[@"on"] boolValue];
        BCFill(r,9,on ? [red() colorWithAlphaComponent:.27] : white(enabled ? .105 : .04));
        BCDrawText(entry[@"label"],r,13,NSFontWeightMedium,on ? red() : white(enabled ? .98 : .28),NSTextAlignmentCenter);
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    for (BCDict control in self.controls) if (NSPointInRect(p,[control[@"rect"] rectValue])) {
        if ([control[@"enabled"] boolValue]) {
            BCGesture(@"overlay",self.slot,control[@"desk"],control[@"action"]);
            BCShowOverlay(nil);
        }
        return;
    }
}
@end

static BCDict control(NSString *name, NSRect frame, NSString *action, NSNumber *desk, BOOL enabled, BOOL on) {
    return @{@"rect":[NSValue valueWithRect:frame],@"label":name,@"desk":desk ?: @0,@"action":action,
             @"enabled":BCB(enabled),@"on":BCB(on)};
}
NSView *BCOverlayView(NSNumber *slot) {
    BCDict client = BCClient(slot);
    if (!client) return nil;
    CGFloat y = 64;
    NSMutableArray *items = [NSMutableArray array], *names = [NSMutableArray array];
    NSArray *screens = BCState[@"screens"];
    for (NSUInteger i=0;i<screens.count;++i) {
        NSArray *cards = BCCards(@(i),YES);
        if (!cards.count) continue;
        NSString *caption = screens.count > 1 ? [NSString stringWithFormat:@"Display %lu  ·  %@",i+1,screens[i][@"display"][@"name"]] : @"Send to workspace";
        [names addObject:@{@"name":caption,@"rect":[NSValue valueWithRect:NSMakeRect(20,y,320,17)]}];
        y += 22;
        CGFloat x = 20;
        for (BCDict card in cards) {
            if (x > 328) { x = 20; y += 38; }
            NSNumber *desk = card[@"id"];
            BOOL current = [client[@"desk"] isEqual:desk];
            NSString *name = [card[@"first_empty"] boolValue] && ![card[@"visible"] boolValue] ? @"+" : card[@"name"];
            [items addObject:control(name,NSMakeRect(x,y,32,32),@"move",desk,!current,current)];
            x += 38;
        }
        y += 43;
    }
    BOOL tiled = [client[@"mode"] isEqual:@"tile"];
    BOOL pinned = [client[@"mode"] isEqual:@"pin"];
    BOOL full = [BCCard(client[@"desk"])[@"fullscreen"] boolValue];
    [items addObject:control(tiled ? @"Float" : @"Tile",NSMakeRect(20,y,102,34),@"float",nil,![client[@"blocked"] boolValue],!tiled)];
    [items addObject:control(pinned ? @"Unpin" : @"Pin",NSMakeRect(128,y,88,34),@"pin",nil,YES,pinned)];
    [items addObject:control(@"Fullscreen",NSMakeRect(222,y,134,34),@"fullscreen",nil,tiled,full)];
    y += 40;
    for (NSUInteger i=0;i<4;++i) [items addObject:control(@[@"←",@"↑",@"↓",@"→"][i],NSMakeRect(20+85.5*i,y,79.5,32),
        @[@"left",@"up",@"down",@"right"][i],nil,tiled && !full,NO)];
    BCWindowMenu *menu = [[BCWindowMenu alloc] initWithFrame:NSMakeRect(0,0,376,y+52)];
    menu.controls = items; menu.slot = slot; menu.displayNames = names;
    return menu;
}
