#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

/* LockScreen27: modern large lock clock, original code.
 * Defensive: private classes resolved at runtime, own overlay
 * window only while device is locked (Darwin notification via
 * CFNotificationCenter, public since iOS 5). */
static UIWindow *lsWindow = nil;
static UILabel *lsTime = nil;
static UILabel *lsDate = nil;
static NSTimer *lsTimer = nil;
static BOOL lsLocked = NO;

@interface LS27 : NSObject
+ (void)refresh;
+ (void)lockChanged:(NSNotification *)n;
@end
@implementation LS27
+ (BOOL)queryLocked {
    /* Poll the real lock state: Darwin names vary 6 vs 7. */
    @try {
        Class c = NSClassFromString(@"SBAwayController");
        id ctrl = [c performSelector:
            @selector(sharedAwayController)];
        if ([ctrl respondsToSelector:@selector(isLocked)])
            return ((BOOL (*)(id, SEL))objc_msgSend)(
                ctrl, @selector(isLocked));
    } @catch (NSException *e) {}
    @try {
        Class c = NSClassFromString(@"SBLockScreenManager");
        id mgr = [c performSelector:@selector(sharedInstance)];
        if ([mgr respondsToSelector:@selector(isUILocked)])
            return ((BOOL (*)(id, SEL))objc_msgSend)(
                mgr, @selector(isUILocked));
    } @catch (NSException *e) {}
    return lsLocked;
}
+ (void)refresh {
    if (!lsWindow) return;
    lsLocked = [self queryLocked];
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    [f setDateFormat:@"HH:mm"];
    lsTime.text = [f stringFromDate:[NSDate date]];
    [f setDateFormat:@"EEEE d MMMM"];
    lsDate.text = [[f stringFromDate:[NSDate date]] capitalizedString];
    [f release];
    lsWindow.hidden = !lsLocked;
}
+ (void)lockChanged:(NSNotification *)n { [self refresh]; }
@end

static void lsDarwin(CFNotificationCenterRef c, void *o,
    CFStringRef name, const void *obj, CFDictionaryRef info) {
    NSString *n = (NSString *)name;
    lsLocked = [n rangeOfString:@"lockstate"].location != NSNotFound
        ? lsLocked : lsLocked;
    /* com.apple.springboard.lockstate carries no payload here;
       treat lockcomplete as locked, unlock as unlocked. */
    if ([n rangeOfString:@"lockcomplete"].location != NSNotFound)
        lsLocked = YES;
    if ([n rangeOfString:@"hasunlocked"].location != NSNotFound ||
        [n rangeOfString:@"unlock"].location != NSNotFound)
        lsLocked = NO;
    [LS27 refresh];
}

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    lsWindow = [[UIWindow alloc] initWithFrame:
        [[UIScreen mainScreen] bounds]];
    lsWindow.windowLevel = UIWindowLevelStatusBar - 1;
    lsWindow.backgroundColor = [UIColor clearColor];
    lsWindow.opaque = NO;
    lsWindow.userInteractionEnabled = NO;
    lsDate = [[UILabel alloc] initWithFrame:
        CGRectMake(0, 52, 320, 24)];
    lsDate.textAlignment = NSTextAlignmentCenter;
    lsDate.textColor = [UIColor whiteColor];
    lsDate.font = [UIFont systemFontOfSize:17];
    lsDate.backgroundColor = [UIColor clearColor];
    lsDate.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
    lsDate.shadowOffset = CGSizeMake(0, 1);
    [lsWindow addSubview:lsDate];
    lsTime = [[UILabel alloc] initWithFrame:
        CGRectMake(0, 74, 320, 92)];
    lsTime.textAlignment = NSTextAlignmentCenter;
    lsTime.textColor = [UIColor whiteColor];
    lsTime.font = [UIFont boldSystemFontOfSize:76];
    lsTime.backgroundColor = [UIColor clearColor];
    lsTime.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
    lsTime.shadowOffset = CGSizeMake(0, 2);
    [lsWindow addSubview:lsTime];
    lsWindow.hidden = YES;
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        lsDarwin, CFSTR("com.apple.springboard.lockcomplete"),
        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        lsDarwin, CFSTR("com.apple.springboard.hasunlocked"),
        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    lsTimer = [[NSTimer scheduledTimerWithTimeInterval:0.5
        target:[LS27 class] selector:@selector(refresh)
        userInfo:nil repeats:YES] retain];
    [LS27 refresh];
}
%end

@interface SBAwayDateView : UIView
@end
%hook SBAwayDateView
- (void)setFrame:(CGRect)frame {
    %orig;
    @try { self.hidden = YES; } @catch (NSException *e) {}
}
%end
