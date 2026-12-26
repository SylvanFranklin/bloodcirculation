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
CGRect BCServerFrame(BCDict info);
NSString *BCSurvey(BOOL interactive, BOOL probe);
NSString *BCApply(NSArray *motions);
NSString *BCFocus(BCDict request);
NSString *BCDetach(BCDict window);
