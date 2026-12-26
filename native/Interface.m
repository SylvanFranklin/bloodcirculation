#import "Interface.h"
#import <objc/runtime.h>

BCDict BCState;
@implementation BCFlipped
- (BOOL)isFlipped { return YES; }
@end

void BCEdit(NSString *group, NSArray *args) {
    BCPost(BC_SETTINGS,BCJSON(@{@"group":group,@"args":args}));
}
void BCEditRule(BCDict rule, NSNumber *index) {
    BCPost(BC_SETTINGS,BCJSON(@{@"group":@"rule",@"rule":rule,@"index":index ?: @0}));
}
void BCCommand(NSString *command) { BCPost(BC_COMMAND,command); }
void BCGesture(NSString *kind, NSNumber *slot, NSNumber *desk, NSString *action) {
    BCPost(BC_POINTER,BCJSON(@{@"kind":kind,@"slot":slot ?: @0,@"desk":desk ?: @0,@"action":action ?: @""}));
}

BCDict BCClient(NSNumber *slot) {
    for (BCDict c in BCState[@"clients"]) if ([c[@"slot"] isEqual:slot]) return c;
    return nil;
}
BCDict BCCard(NSNumber *desk) {
    for (BCDict c in BCState[@"cards"]) if ([c[@"id"] isEqual:desk]) return c;
    return nil;
}
NSArray *BCCards(NSNumber *display, BOOL condensed) {
    NSMutableArray *cards = [NSMutableArray array];
    for (BCDict card in BCState[@"cards"]) {
        if (display && ![card[@"display"] isEqual:display]) continue;
        if (condensed && ![card[@"occupied"] boolValue] && ![card[@"visible"] boolValue] && ![card[@"first_empty"] boolValue]) continue;
        [cards addObject:card];
    }
    return cards;
}
id BCAddress(BCDict card) {
    NSString *name = card[@"name"];
    return name.integerValue ? @(name.integerValue) : (name ?: @"");
}
NSRect BCScreenArea(NSNumber *display) {
    NSArray *screens = BCState[@"screens"];
    NSUInteger d = display.unsignedIntegerValue;
    if (d >= screens.count) return NSScreen.mainScreen.visibleFrame;
    return BCCocoaFrame(screens[d][@"display"][@"frame"]);
}

static NSArray *applicationInfo(NSString *bundle) {
    if (!bundle.length) return @[[NSImage imageNamed:NSImageNameApplicationIcon],@"Window"];
    static NSCache *cache;
    if (!cache) { cache = [NSCache new]; cache.countLimit = 192; }
    NSArray *entry = [cache objectForKey:bundle];
    if (entry) return entry;
    NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle];
    NSImage *icon = url ? [NSWorkspace.sharedWorkspace iconForFile:url.path] : nil;
    NSString *name = url ? [NSFileManager.defaultManager displayNameAtPath:url.path] : nil;
    if ([name hasSuffix:@".app"]) name = name.stringByDeletingPathExtension;
    entry = @[icon ?: [NSImage imageNamed:NSImageNameApplicationIcon], name ?: bundle.pathExtension ?: bundle];
    [cache setObject:entry forKey:bundle];
    return entry;
}
NSImage *BCIcon(NSString *bundle) { return applicationInfo(bundle)[0]; }
NSString *BCAppName(NSString *bundle) { return applicationInfo(bundle)[1]; }

NSString *BCChord(BCDict chord, BOOL raw) {
    unsigned flags = [chord[@"mods"] unsignedIntValue];
    NSMutableArray *parts = [NSMutableArray array];
    if (flags & 4) [parts addObject:raw ? @"ctrl" : @"⌃"];
    if (flags & 1) [parts addObject:raw ? @"alt" : @"⌥"];
    if (flags & 2) [parts addObject:raw ? @"shift" : @"⇧"];
    if (flags & 8) [parts addObject:raw ? @"cmd" : @"⌘"];
    NSString *key = chord[@"key"];
    if (key.length) {
        NSString *alias = @{@"space":@"Space",@"return":@"↩",@"tab":@"⇥",@"escape":@"⎋",@"backspace":@"⌫",
                            @"left":@"←",@"right":@"→",@"down":@"↓",@"up":@"↑"}[key];
        [parts addObject:raw ? key : (alias ?: key.uppercaseString)];
    }
    return [parts componentsJoinedByString:raw ? @"+" : @""];
}
NSString *BCHint(NSString *command) {
    for (BCDict binding in BCState[@"bindings"])
        if ([binding[@"command"] isEqual:command]) return BCChord(binding[@"chord"],NO);
    return @"";
}

NSColor *BCAccent(void) {
    return [NSColor colorWithName:@"Circulation" dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        return dark ? [NSColor colorWithSRGBRed:1 green:.38 blue:.40 alpha:1] :
                      [NSColor colorWithSRGBRed:.78 green:.10 blue:.20 alpha:1];
    }];
}
NSImage *BCSymbol(NSString *name, CGFloat size) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
void BCFill(NSRect rect, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}
void BCOutline(NSRect rect, CGFloat radius, CGFloat width, NSColor *color) {
    [color setStroke];
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    path.lineWidth = width;
    [path stroke];
}
void BCDrawIcon(NSImage *icon, NSRect frame) {
    [icon drawInRect:frame fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
void BCDrawText(NSString *text, NSRect rect, CGFloat size, NSFontWeight weight, NSColor *color, NSTextAlignment alignment) {
    NSFont *font = [NSFont systemFontOfSize:size weight:weight];
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.alignment = alignment;
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color, NSParagraphStyleAttributeName:para};
    CGFloat h = ceil([text sizeWithAttributes:attrs].height);
    rect.origin.y = round(NSMidY(rect) - h/2.0);
    rect.size.height = h;
    [text drawInRect:rect withAttributes:attrs];
}

// Three unequal tiles flank a central channel. The same mark is used at
// status-item, preference and app-icon scale.
NSImage *BCLogo(CGFloat size, BOOL mono) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(size,size) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
        CGFloat u = NSWidth(bounds) / 100;
        NSColor *mark = mono ? NSColor.blackColor : NSColor.whiteColor;
        if (!mono) {
            NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:1 green:.28 blue:.32 alpha:1]
                                                          endingColor:[NSColor colorWithSRGBRed:.63 green:.02 blue:.17 alpha:1]];
            [g drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:23*u yRadius:23*u] angle:72];
        }
        CGFloat inset = mono ? 4 : 18;
        BCFill(NSMakeRect(inset*u,inset*u,(47-inset)*u,(100-inset*2)*u),8*u,mark);
        BCFill(NSMakeRect(54*u,inset*u,(46-inset)*u,(54-inset)*u),8*u,mark);
        BCFill(NSMakeRect(54*u,61*u,(46-inset)*u,(39-inset)*u),8*u,mark);
        return YES;
    }];
    image.template = mono;
    return image;
}

void BCLayoutGlyph(BCDict card, NSRect rect, NSColor *tint) {
    NSArray *layout = card[@"layout"];
    if (!layout.count) { BCOutline(NSInsetRect(rect,.5,.5),2,1,tint); return; }
    if ([card[@"fullscreen"] boolValue]) { BCFill(rect,2,tint); return; }
    NSRect source = NSZeroRect;
    for (BCDict tile in layout) source = NSUnionRect(source,BCRect(tile));
    if (NSIsEmptyRect(source)) return;
    CGFloat sx = NSWidth(rect)/NSWidth(source), sy = NSHeight(rect)/NSHeight(source);
    for (BCDict tile in layout) {
        NSRect r = BCRect(tile);
        r = NSMakeRect(NSMinX(rect)+(NSMinX(r)-NSMinX(source))*sx,NSMinY(rect)+(NSMinY(r)-NSMinY(source))*sy,
                       NSWidth(r)*sx,NSHeight(r)*sy);
        if (NSWidth(r) > 1 && NSHeight(r) > 1) BCFill(NSInsetRect(r,.6,.6),1.5,tint);
    }
}

@interface BCHandler : NSObject
@property (copy) void (^block)(id);
@end
@implementation BCHandler
- (void)performAction:(id)sender { if (self.block) self.block(sender); }
@end
void BCAction(id object, void (^block)(id)) {
    BCHandler *handler = [BCHandler new];
    handler.block = block;
    static char key;
    objc_setAssociatedObject(object,&key,handler,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [object setTarget:handler];
    [object setAction:@selector(performAction:)];
}
NSMenuItem *BCItem(NSMenu *menu, NSString *title, NSString *key, dispatch_block_t block) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:key ?: @""];
    if (block) BCAction(item,^(id sender){ (void)sender; block(); });
    item.enabled = block != nil;
    [menu addItem:item];
    return item;
}
NSButton *BCButton(NSString *title, NSRect frame, dispatch_block_t block) {
    NSButton *button = [NSButton buttonWithTitle:title target:nil action:NULL];
    button.frame = frame;
    button.bezelStyle = NSBezelStyleRounded;
    button.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    if (block) BCAction(button,^(id sender){ (void)sender; block(); });
    return button;
}
NSTextField *BCLabel(NSString *title, NSRect frame, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:title ?: @""];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    return label;
}
@interface BCPlate : BCFlipped
@property NSColor *fill;
@property CGFloat radius;
@end
@implementation BCPlate
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BCFill(self.bounds,self.radius,self.fill);
}
@end
NSView *BCBox(NSRect frame, CGFloat radius, NSColor *fill) {
    BCPlate *box = [[BCPlate alloc] initWithFrame:frame];
    box.fill = fill; box.radius = radius;
    return box;
}
