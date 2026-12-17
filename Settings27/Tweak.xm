#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

/* Settings27: flat modern restyle of Preferences only. */
%hook UITableViewCell
- (void)layoutSubviews {
    %orig;
    @try {
        self.backgroundColor = [UIColor whiteColor];
        self.contentView.backgroundColor = [UIColor whiteColor];
        self.textLabel.textColor =
            [UIColor colorWithWhite:0.08 alpha:1];
        self.textLabel.font = [UIFont systemFontOfSize:16];
        if (self.detailTextLabel)
            self.detailTextLabel.textColor =
                [UIColor colorWithWhite:0.45 alpha:1];
        self.layer.cornerRadius = 10;
        self.layer.masksToBounds = YES;
    } @catch (NSException *e) {}
}
%end
%hook UITableView
- (void)layoutSubviews {
    %orig;
    @try {
        self.backgroundColor =
            [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1];
        self.backgroundView = nil;
        self.separatorColor =
            [UIColor colorWithWhite:0.85 alpha:1];
        self.separatorStyle =
            UITableViewCellSeparatorStyleSingleLine;
    } @catch (NSException *e) {}
}
%end
%hook UINavigationBar
- (void)layoutSubviews {
    %orig;
    @try {
        self.barStyle = UIBarStyleDefault;
        self.tintColor =
            [UIColor colorWithRed:0 green:0.48 blue:1 alpha:1];
        if ([self respondsToSelector:@selector(setBarTintColor:)])
            [self setBarTintColor:
                [UIColor colorWithWhite:0.97 alpha:1]];
        if ([self respondsToSelector:@selector(setTranslucent:)])
            [self setTranslucent:YES];
    } @catch (NSException *e) {}
}
%end
