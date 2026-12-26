#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>
#import "../platform/driver.h"

#define BCB(value) ((value) ? @YES : @NO)
typedef NSDictionary<NSString *, id> *BCDict;

extern BCCallbacks BCPort;
extern BOOL BCSleeping;
extern BOOL BCOverview;
extern BOOL BCScene;

void BCMainSync(dispatch_block_t block);
void BCPost(int kind, NSString *text);
void BCWake(void);
NSString *BCString(id value);
NSString *BCError(NSString *reason);
NSString *BCJSON(id value);
id BCParse(NSString *value);
BCDict BCFrame(CGRect frame);
CGRect BCRect(BCDict d);
NSRect BCCocoaFrame(BCDict frame);
NSPoint BCPointer(void);
NSArray *BCScreens(void);
NSString *BCLogin(void);
BOOL BCOptionSymbols(void);
NSString *BCSystemRequest(NSString *op, NSString *body);
NSString *BCUIRequest(NSString *op, NSString *body);
NSString *BCInputRequest(NSString *op, NSString *body);
NSString *BCWindowRequest(NSString *op, NSString *body);
BOOL BCObserveSpace(BOOL shield);
void BCCancelPointer(void);
void BCObserveStart(void);
void BCObserveRefresh(void);
void BCObserveStop(void);

BCDict BCAppIdentity(NSRunningApplication *app);
BOOL BCMatches(BCDict key);
CGWindowID BCWindowNumber(AXUIElementRef window);
BOOL BCElement(id value);
id BCAttribute(AXUIElementRef element, NSString *key);
id BCFind(BCDict window);
NSArray *BCServerList(void);
NSArray *BCServerItems(NSArray<NSNumber *> *numbers);
CGRect BCServerFrame(BCDict info);
NSString *BCTransition(void);
NSString *BCSurvey(BOOL interactive, BOOL probe);
NSString *BCApply(NSArray *motions);
NSString *BCFocus(BCDict request);
NSString *BCDetach(BCDict window);

NSString *BCKeyName(CGKeyCode code, BOOL shifted);
BOOL BCEnablePointer(void);
BOOL BCActiveScrub(NSNumber *serial);
void BCDisablePointer(void);
void BCApplyInputState(BCDict model);
void BCReleaseCommandTab(void);
void BCSecureInputNotice(void);
void BCSetConfigWatch(NSString *path);

void BCShowOverlay(NSNumber *slot);
BOOL BCPointerInPanels(void);
void BCSwitchKey(NSString *key);
BOOL BCSwitchActive(void);
BOOL BCRecording(void);
void BCRecordKey(unsigned short code, unsigned mask);
void BCPreview(BCDict frame);
void BCScrub(BCDict note);
void BCSuspendHotkeys(BOOL suspend);
BOOL BCPracticing(void);
BOOL BCPracticeKey(unsigned short code, unsigned mask);
void BCEndPractice(void);
