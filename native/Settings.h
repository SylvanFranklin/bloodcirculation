#import "Interface.h"

enum { BCWidth = 846, BCHeight = 652, BCSide = 196, BCContent = BCWidth-BCSide-60 };
@interface BCPreferences : NSObject <NSWindowDelegate>
@property NSWindow *window;
@property NSView *canvas, *sidebar, *doc, *group;
@property NSScrollView *scroll;
@property NSString *pane, *highlight;
@property NSMutableDictionary *anchors;
@property CGFloat y;
@property NSArray *revision;
@property id keyHandler;
@property NSString *query;
@property NSUInteger tutorial;
- (NSView *)compose:(NSString *)pane height:(CGFloat)height;
- (void)go:(NSString *)pane highlight:(NSString *)highlight;
- (void)refresh;
- (void)section:(NSString *)title key:(NSString *)key;
- (NSView *)row:(NSString *)title info:(NSString *)info key:(NSString *)key width:(CGFloat)width;
- (void)note:(NSString *)text;
- (void)toggle:(NSString *)title info:(NSString *)info key:(NSString *)key;
- (void)choice:(NSString *)title info:(NSString *)info key:(NSString *)key options:(NSArray *)options;
- (void)number:(NSString *)title info:(NSString *)info key:(NSString *)key;
@end
@interface BCPreferences (Controls)
- (void)general;
- (void)layout;
- (void)experiments;
- (void)activity;
- (void)playground;
@end
@interface BCPreferences (Routing)
- (void)rules;
- (void)workspaces;
- (void)editRule:(BCDict)rule;
@end
@interface BCPreferences (Recording)
- (void)shortcuts;
- (void)cancelRecording;
@end
@interface BCPreferences (Onboarding)
- (void)setup;
@end
NSSwitch *BCSwitch(NSView *parent, BOOL on, void (^action)(BOOL on));
NSPopUpButton *BCPicker(NSRect frame, NSArray *options, id current, void (^action)(id selected));
void BCConfirm(NSString *title, NSString *description, NSString *confirm, dispatch_block_t block);
void BCField(NSView *row, NSInteger width, NSString *value, NSString *placeholder, void (^action)(NSString *value));
void BCChange(NSString *key, NSString *value);
void BCShowFile(NSString *path);
id BCPref(NSString *key);
void BCStopRecording(void);
void BCSetupClosed(void);
