#import "Circulation.h"

// AppKit owns the latest read-only projection. All mutations go back to the
// Blood worker, including context menus, setup and preferences.
extern BCDict BCState;
void BCEdit(NSString *group, NSArray *args);
void BCEditRule(BCDict rule, NSNumber *index);
void BCCommand(NSString *command);
void BCGesture(NSString *kind, NSNumber *slot, NSNumber *desk, NSString *action);
BCDict BCClient(NSNumber *slot);
BCDict BCCard(NSNumber *desk);
NSArray *BCCards(NSNumber *display, BOOL condensed);
id BCAddress(BCDict card);
NSRect BCScreenArea(NSNumber *display);
NSImage *BCIcon(NSString *bundle);
NSString *BCAppName(NSString *bundle);
NSString *BCChord(BCDict chord, BOOL raw);
NSString *BCRecordedKey(unsigned short code);
NSString *BCHint(NSString *command);
NSColor *BCAccent(void);
NSImage *BCSymbol(NSString *name, CGFloat size);
NSImage *BCLogo(CGFloat size, BOOL monochrome);
void BCDrawIcon(NSImage *icon, NSRect frame);
void BCDrawText(NSString *text, NSRect rect, CGFloat size, NSFontWeight weight, NSColor *color, NSTextAlignment alignment);
void BCFill(NSRect rect, CGFloat radius, NSColor *color);
void BCOutline(NSRect rect, CGFloat radius, CGFloat width, NSColor *color);
void BCLayoutGlyph(BCDict card, NSRect rect, NSColor *tint);
void BCAction(id object, void (^block)(id sender));
NSMenuItem *BCItem(NSMenu *menu, NSString *title, NSString *key, dispatch_block_t block);
NSButton *BCButton(NSString *title, NSRect frame, dispatch_block_t block);
NSTextField *BCLabel(NSString *title, NSRect frame, CGFloat size, NSFontWeight weight, NSColor *color);
NSView *BCBox(NSRect frame, CGFloat radius, NSColor *fill);
void BCNotify(NSString *message);
void BCShowSettings(NSString *pane, NSString *highlight);
void BCRefreshSettings(void);
void BCToggleTiling(void);
NSView *BCSettingsView(NSString *pane);
NSView *BCSwitcherView(void);
NSView *BCOverlayView(NSNumber *slot);
void BCMoveMarker(NSView *view, BCDict position);
NSView *BCHUDView(NSNumber *display, NSNumber *target);
void BCUpdatePanels(void);
void BCUpdateSwitcher(void);
void BCUpdateStatus(void);
void BCShowHUD(void);
void BCClosePanels(void);
NSPanel *BCPanel(BOOL interactive);
void BCPlace(NSPanel *panel, NSView *content, NSPoint center, NSRect area);
BOOL BCIsShowingSettings(void);
BOOL BCWriteScene(NSString *pane, NSString *output);
@interface BCFlipped : NSView
@end
// Geometry for hit testing is computed once for the same rectangles we draw.
NSArray *BCMiniTiles(BCDict card, NSRect area);
void BCDrawMiniTiles(NSArray *tiles, NSNumber *selected);
void BCRecentApplication(NSRunningApplication *app);
void BCShowSample(NSString *pane);
