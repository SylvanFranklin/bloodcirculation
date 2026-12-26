#import "Interface.h"

@interface BCFloatingPanel : NSPanel
@end
@implementation BCFloatingPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end
static NSHashTable<NSPanel *> *panels;
static NSPanel *preview, *ring, *notice, *scrub, *overlay, *shade;
static NSMutableArray<NSPanel *> *dims, *huds;
static NSNumber *overlaySlot;
static NSUInteger hudEpoch, noticeEpoch, scrubEpoch;

NSPanel *BCPanel(BOOL interactive) {
    BCFloatingPanel *p = [[BCFloatingPanel alloc] initWithContentRect:NSMakeRect(0,0,16,16)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.animationBehavior = NSWindowAnimationBehaviorNone;
    p.ignoresMouseEvents = !interactive;
    p.acceptsMouseMovedEvents = interactive;
    p.hidesOnDeactivate = NO;
    p.hasShadow = interactive;
    p.level = interactive ? NSStatusWindowLevel : NSFloatingWindowLevel;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary |
                           NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorStationary;
    p.releasedWhenClosed = NO;
    if (!panels) panels = [NSHashTable weakObjectsHashTable];
    [panels addObject:p];
    return p;
}
BOOL BCPointerInPanels(void) {
    NSPoint point = NSEvent.mouseLocation;
    for (NSPanel *panel in panels)
        if (!panel.ignoresMouseEvents && panel.visible && NSPointInRect(point,panel.frame)) return YES;
    return NO;
}

void BCPlace(NSPanel *panel, NSView *content, NSPoint center, NSRect area) {
    if (BCScene || BCSleeping || BCOverview || NSIsEmptyRect(area)) return;
    NSRect frame = content.frame;
    frame.origin.x = round(MIN(NSMaxX(area)-NSWidth(frame),MAX(NSMinX(area),center.x-NSWidth(frame)/2)));
    frame.origin.y = round(MIN(NSMaxY(area)-NSHeight(frame),MAX(NSMinY(area),center.y-NSHeight(frame)/2)));
    [panel setFrame:frame display:NO];
    if (content != panel.contentView) panel.contentView = content;
    [panel orderFrontRegardless];
}

@interface BCBorder : NSView
@property BOOL tinted;
@end
@implementation BCBorder
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    NSRect r = NSInsetRect(self.bounds,1.5,1.5);
    NSColor *tint = NSColor.controlAccentColor;
    if (self.tinted) BCFill(r,14,[tint colorWithAlphaComponent:.14]);
    BCOutline(r,14,2,[tint colorWithAlphaComponent:self.tinted ? .9 : .7]);
}
@end

static NSPanel *border(NSPanel *panel, NSRect rect, BOOL tinted) {
    if (!panel) {
        panel = BCPanel(NO);
        BCBorder *view = [[BCBorder alloc] initWithFrame:rect];
        view.tinted = tinted;
        panel.contentView = view;
    }
    if (!NSEqualRects(rect,panel.frame)) [panel setFrame:rect display:YES];
    if (!panel.visible) [panel orderFrontRegardless];
    return panel;
}

void BCPreview(BCDict frame) {
    if (!frame || BCScene || BCSleeping || BCOverview) { [preview orderOut:nil]; return; }
    NSRect rect = BCCocoaFrame(frame);
    if (!NSIsEmptyRect(rect)) preview = border(preview,rect,YES);
}

static void clearGroup(NSArray *group) {
    for (NSPanel *p in group) [p orderOut:nil];
}

void BCClosePanels(void) {
    clearGroup(panels.allObjects);
    ++hudEpoch; ++scrubEpoch; ++noticeEpoch;
    overlaySlot = nil;
    if (BCSwitchActive()) BCSwitchKey(@"cancel");
}

void BCUpdatePanels(void) {
    if (![BCState[@"agent"][@"automatic"] boolValue] || BCSleeping || BCOverview || BCScene) {
        BCClosePanels();
        return;
    }
    BCDict features = BCState[@"labs"];
    BCDict focused = BCClient(BCState[@"focused"]);
    if ([features[@"focus_border"] boolValue] && [focused[@"shown"] boolValue] &&
        !BCIsShowingSettings() && !BCSwitchActive() && !NSEvent.pressedMouseButtons) {
        NSRect rect = NSIntersectionRect(BCScreenArea(focused[@"display"]),BCCocoaFrame(focused[@"frame"]));
        if (NSWidth(rect) >= 40 && NSHeight(rect) >= 40) ring = border(ring,rect,NO);
        else [ring orderOut:nil];
    } else [ring orderOut:nil];
    if (![BCState[@"prefs"][@"hud"] boolValue]) clearGroup(huds);
    if (overlaySlot && (![BCClient(overlaySlot)[@"shown"] boolValue] || ![features[@"window_overlay"] boolValue])) BCShowOverlay(nil);
    if (!dims) dims = [NSMutableArray array];
    NSUInteger used = 0;
    if ([features[@"dim_inactive_displays"] boolValue] && !BCIsShowingSettings()) {
        for (NSUInteger i=0;i<[BCState[@"screens"] count];++i) {
            if (i == [BCState[@"display"] unsignedIntegerValue]) continue;
            BOOL managed = NO;
            for (BCDict card in BCState[@"cards"]) {
                if ([card[@"display"] unsignedIntegerValue] == i && [card[@"visible"] boolValue]) {
                    managed = YES;
                    break;
                }
            }
            if (!managed) continue;
            if (dims.count <= used) {
                NSPanel *dim = BCPanel(NO);
                dim.backgroundColor = [NSColor colorWithWhite:0 alpha:.14];
                [dims addObject:dim];
            }
            NSPanel *dim = dims[used++];
            NSRect frame = BCScreenArea(@(i));
            if (!NSEqualRects(dim.frame,frame)) [dim setFrame:frame display:YES];
            if (!dim.visible) [dim orderFrontRegardless];
        }
    }
    while (used < dims.count) [dims[used++] orderOut:nil];
}

void BCShowOverlay(NSNumber *slot) {
    if (!slot || BCScene || BCSleeping || BCOverview || ![BCClient(slot)[@"shown"] boolValue]) {
        [overlay orderOut:nil]; [shade orderOut:nil]; overlaySlot = nil;
        return;
    }
    if ([slot isEqual:overlaySlot] && overlay.visible) return;
    BCDict window = BCClient(slot);
    NSRect area = BCScreenArea(window[@"display"]), frame = NSIntersectionRect(BCCocoaFrame(window[@"frame"]),area);
    if (NSIsEmptyRect(frame)) { BCShowOverlay(nil); return; }
    overlaySlot = slot;
    if (!overlay) overlay = BCPanel(YES);
    if (!shade) shade = BCPanel(NO);
    NSView *card = BCOverlayView(slot);
    if (!card) { BCShowOverlay(nil); return; }
    [shade setFrame:frame display:NO];
    shade.contentView = BCBox(NSMakeRect(0,0,NSWidth(frame),NSHeight(frame)),12,[NSColor colorWithWhite:0 alpha:.23]);
    [shade orderFrontRegardless];
    BCPlace(overlay,card,NSMakePoint(NSMidX(frame),NSMidY(frame)),area);
}

static void showCapsule(NSPanel *panel, NSNumber *display, NSNumber *desk) {
    NSRect area = BCScreenArea(display);
    NSView *v = BCHUDView(display,desk);
    if (!v) { [panel orderOut:nil]; return; }
    BOOL top = [BCState[@"prefs"][@"hud_position"] isEqual:@"top"];
    CGFloat y = top ? NSMaxY(area)-NSHeight(v.frame)/2-22 : NSMinY(area)+NSHeight(v.frame)/2+22;
    panel.alphaValue = 1;
    BCPlace(panel,v,NSMakePoint(NSMidX(area),y),area);
}

static void expireHUD(NSUInteger ticket) {
    if (ticket != hudEpoch) return;
    for (NSPanel *p in huds) if (p.visible && NSPointInRect(NSEvent.mouseLocation,p.frame)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ expireHUD(ticket); });
        return;
    }
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) { clearGroup(huds); return; }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){
        context.duration = .16;
        for (NSPanel *p in huds) p.animator.alphaValue = 0;
    } completionHandler:^{ if (ticket == hudEpoch) clearGroup(huds); }];
}

void BCShowHUD(void) {
    if (BCScene || BCSleeping || BCOverview || ![BCState[@"agent"][@"automatic"] boolValue]) return;
    if (!huds) huds = [NSMutableArray array];
    NSUInteger epoch = ++hudEpoch;
    NSUInteger count = [BCState[@"screens"] count];
    for (NSUInteger i=0;i<count;++i) {
        if (huds.count <= i) [huds addObject:BCPanel(YES)];
        showCapsule(huds[i],@(i),nil);
    }
    for (NSUInteger i=count;i<huds.count;++i) [huds[i] orderOut:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ expireHUD(epoch); });
}

void BCScrub(BCDict note) {
    if (note && !BCActiveScrub(note[@"generation"])) return;
    BCDict c = BCCard(note[@"desk"]);
    NSUInteger ticket = ++scrubEpoch;
    if (!note || !c || BCScene || BCSleeping) { [scrub orderOut:nil]; return; }
    if (!scrub) scrub = BCPanel(NO);
    static NSNumber *track;
    if (!scrub.visible || ![track isEqual:note[@"generation"]]) {
        track = note[@"generation"];
        showCapsule(scrub,c[@"display"],c[@"id"]);
    }
    BCMoveMarker(scrub.contentView,note);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4000*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (ticket == scrubEpoch) [scrub orderOut:nil];
    });
}

void BCNotify(NSString *message) {
    if (BCScene && !BCIsShowingSettings()) return;
    if (!notice) notice = BCPanel(NO);
    NSScreen *screen = NSApp.keyWindow.screen ?: NSScreen.mainScreen;
    NSRect area = screen.visibleFrame;
    CGFloat width = MIN(NSWidth(area)-32,MAX(240,[message sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13]}].width+60));
    NSView *v = BCBox(NSMakeRect(0,0,width,48),15,[NSColor colorWithWhite:.10 alpha:.96]);
    NSTextField *label = BCLabel(message,NSMakeRect(18,15,width-36,20),13,NSFontWeightMedium,NSColor.whiteColor);
    label.alignment = NSTextAlignmentCenter;
    [v addSubview:label];
    notice.level = NSPopUpMenuWindowLevel;
    BCPlace(notice,v,NSMakePoint(NSMidX(area),NSMinY(area)+88),area);
    NSUInteger ticket = ++noticeEpoch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (ticket == noticeEpoch) [notice orderOut:nil];
    });
}

void BCSecureInputNotice(void) {
    static NSTimeInterval last;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now-last < 5) return;
    last = now;
    NSString *app = BCString(BCState[@"secure_app"]);
    BCNotify(app.length ? [app stringByAppendingString:@" is using Secure Input. Option shortcuts may be blocked."] :
        @"Secure Input is on. Option shortcuts may be blocked.");
}
