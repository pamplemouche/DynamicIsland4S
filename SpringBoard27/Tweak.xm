#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
/* SpringBoard27: flat dock, clean labels, no icon gloss.
 * Private classes hooked by name; absent classes are skipped
 * by Logos at load. Original code, no Apple assets. */
@interface SBDockView : UIView
@end
%hook SBDockView
- (void)layoutSubviews {
    %orig;
    @try {
        self.backgroundColor =
            [UIColor colorWithWhite:1 alpha:0.28];
        self.layer.cornerRadius = 22;
        self.layer.masksToBounds = YES;
        for (UIView *sub in [self subviews]) {
            if ([sub isKindOfClass:[UIImageView class]])
                sub.hidden = YES;
        }
    } @catch (NSException *e) {}
}
%end

@interface SBIconLabelView : UIView
@end
%hook SBIconLabelView
- (void)layoutSubviews {
    %orig;
    @try {
        self.backgroundColor = [UIColor clearColor];
        self.layer.shadowOpacity = 0;
    } @catch (NSException *e) {}
}
%end

@interface SBIconImageView : UIView
@end
%hook SBIconImageView
- (void)layoutSubviews {
    %orig;
    @try {
        self.layer.shadowOpacity = 0;
        for (UIView *sub in [self subviews]) {
            NSString *cls = NSStringFromClass([sub class]);
            if ([cls rangeOfString:@"Gloss"].location != NSNotFound ||
                [cls rangeOfString:@"Shadow"].location != NSNotFound)
                sub.hidden = YES;
        }
    } @catch (NSException *e) {}
}
%end
