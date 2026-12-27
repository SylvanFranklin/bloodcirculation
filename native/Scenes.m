// Offscreen image generation for UI tests. No ordered windows, Accessibility,
// input observation, menu-bar items, network requests or file-backed settings.
#import "Interface.h"

@interface BCIconCanvas : BCFlipped
@end
@implementation BCIconCanvas
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    NSRect tile = NSInsetRect(self.bounds,49,49);
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:.20];
    shadow.shadowOffset = NSMakeSize(0,-5); shadow.shadowBlurRadius = 9;
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    BCDrawIcon(BCLogo(NSWidth(tile),NO),tile);
    [NSGraphicsContext restoreGraphicsState];
}
@end

static NSView *sceneView(NSString *pane) {
    if ([pane isEqual:@"icon"]) return [[BCIconCanvas alloc] initWithFrame:NSMakeRect(0,0,512,512)];
    if ([pane isEqual:@"switcher"]) return BCSwitcherView();
    if ([pane isEqual:@"overlay"]) return BCOverlayView(BCState[@"focused"]);
    if ([pane isEqual:@"scrub"]) {
        NSView *view = BCHUDView(@0,@2);
        BCMoveMarker(view,@{@"desk":@3});
        return view;
    }
    if ([pane isEqual:@"hud"] || [pane isEqual:@"hud-layouts"]) {
        if ([pane isEqual:@"hud-layouts"]) {
            NSMutableDictionary *state = [BCState mutableCopy], *prefs = [state[@"prefs"] mutableCopy];
            prefs[@"hud_style"] = @"layouts"; state[@"prefs"] = prefs; BCState = state;
        }
        return BCHUDView(@0,nil);
    }
    if ([@[@"general",@"layout",@"rules",@"workspaces",@"shortcuts",@"labs",@"activity",@"setup",
           @"playground",@"tour",@"arrange",@"updates"] containsObject:pane]) return BCSettingsView(pane);
    return nil;
}

BOOL BCWriteScene(NSString *pane, NSString *output) {
    if (!BCScene || !BCState || ![output.pathExtension.lowercaseString isEqual:@"png"]) return NO;
    BOOL dark = [pane hasPrefix:@"dark-"];
    if (dark) pane = [pane substringFromIndex:5];
    NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSView *v = sceneView(pane);
    if (!v || NSIsEmptyRect(v.frame)) return NO;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    w.opaque = NO;
    w.backgroundColor = NSColor.clearColor;
    w.appearance = NSApp.appearance;
    w.contentView = v;
    [v layoutSubtreeIfNeeded];
    [v displayIfNeeded];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:ceil(NSWidth(v.bounds)*2) pixelsHigh:ceil(NSHeight(v.bounds)*2)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    rep.size = v.bounds.size;
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [data writeToFile:output options:NSDataWritingAtomic error:NULL];
}

void BCShowSample(NSString *pane) {
    if (!BCScene) return;
    if (![@[@"hud",@"hud-layouts",@"scrub",@"switcher",@"overlay"] containsObject:pane]) {
        BCShowSettings(pane,nil);
        return;
    }
    NSView *view = sceneView(pane);
    if (!view) return;
    static NSWindow *sample;
    NSRect frame = NSInsetRect(view.bounds,-25,-25);
    frame.origin = NSZeroPoint;
    sample = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    sample.animationBehavior = NSWindowAnimationBehaviorNone;
    sample.title = @"bloodcirculation  ·  Preview";
    sample.releasedWhenClosed = NO;
    [view setFrameOrigin:NSMakePoint(25,25)];
    [sample.contentView addSubview:view];
    [sample center];
    [sample makeKeyAndOrderFront:nil];
    [NSApp activate];
}
