#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>
#import <math.h>

/*
 * DynamicIsland4S
 *
 * A deliberately small, legacy-safe Dynamic Island for the iPhone 4S:
 * armv7 only, iOS 6.1.3 / 7.1.2, 320x480 points, no iOS 8+ API.
 * Manual retain/release is used so the code does not depend on ARC
 * runtime behaviour in SpringBoard on iOS 6.
 */

typedef enum {
    DIModeCompact = 0,
    DIModeBattery,
    DIModeMedia,
    DIModeManual
} DIMode;

/* Minimal private SpringBoard interfaces, resolved at runtime only.
 * Nothing here is linked against a private framework. */
@protocol DISBMediaController <NSObject>
- (BOOL)isPlaying;
- (id)nowPlayingApplication;
- (void)togglePlayPause;
@end

@protocol DISBApplication <NSObject>
- (NSString *)displayName;
- (NSString *)bundleIdentifier;
@end

@interface DIWindow : UIWindow <UIGestureRecognizerDelegate> {
    UIView *_pillView;
    UIImageView *_batteryIconView;
    UILabel *_batteryLabel;
    UILabel *_titleLabel;
    UIButton *_playPauseButton;
    MPMusicPlayerController *_musicPlayer;
    NSTimer *_collapseTimer;
    BOOL _expanded;
    BOOL _isPlaying;
    BOOL _hasMedia;
    DIMode _mode;
}

@property (nonatomic, retain) UIView *pillView;

- (void)showBattery;
- (void)handleMediaChange;
- (void)collapse;
@end

@implementation DIWindow

@synthesize pillView = _pillView;

#pragma mark - Frames

- (CGRect)compactFrame {
    /* CGRectGetWidth/CGRectContainsPoint are external CoreGraphics
     * symbols in the 7.1 SDK and CoreGraphics is not linked here, so
     * the geometry is computed directly. */
    CGFloat width = self.bounds.size.width;
    return CGRectMake((width - 96.0f) / 2.0f, 2.0f, 96.0f, 20.0f);
}

- (CGRect)expandedFrame {
    /* CGRectGetWidth/CGRectContainsPoint are external CoreGraphics
     * symbols in the 7.1 SDK and CoreGraphics is not linked here, so
     * the geometry is computed directly. */
    CGFloat width = self.bounds.size.width;
    return CGRectMake((width - 260.0f) / 2.0f, 2.0f, 260.0f, 52.0f);
}

#pragma mark - Drawn icons (no emoji/font dependency on iOS 6)

+ (UIImage *)playImage {
    static UIImage *image = nil;
    if (image == nil) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(18.0f, 18.0f), NO, 2.0f);
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(5.0f, 3.0f)];
        [path addLineToPoint:CGPointMake(15.0f, 9.0f)];
        [path addLineToPoint:CGPointMake(5.0f, 15.0f)];
        [path closePath];
        [[UIColor whiteColor] setFill];
        [path fill];
        image = [UIGraphicsGetImageFromCurrentImageContext() retain];
        UIGraphicsEndImageContext();
    }
    return image;
}

+ (UIImage *)pauseImage {
    static UIImage *image = nil;
    if (image == nil) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(18.0f, 18.0f), NO, 2.0f);
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.0f, 3.0f, 3.5f, 12.0f)
                                    cornerRadius:1.0f] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(10.5f, 3.0f, 3.5f, 12.0f)
                                    cornerRadius:1.0f] fill];
        image = [UIGraphicsGetImageFromCurrentImageContext() retain];
        UIGraphicsEndImageContext();
    }
    return image;
}

+ (UIImage *)boltImage {
    static UIImage *image = nil;
    if (image == nil) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(18.0f, 24.0f), NO, 2.0f);
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(10.5f, 1.0f)];
        [path addLineToPoint:CGPointMake(3.0f, 13.5f)];
        [path addLineToPoint:CGPointMake(8.0f, 13.5f)];
        [path addLineToPoint:CGPointMake(6.5f, 23.0f)];
        [path addLineToPoint:CGPointMake(15.5f, 9.5f)];
        [path addLineToPoint:CGPointMake(10.0f, 9.5f)];
        [path closePath];
        [[UIColor colorWithRed:0.35f green:0.95f blue:0.45f alpha:1.0f] setFill];
        [path fill];
        image = [UIGraphicsGetImageFromCurrentImageContext() retain];
        UIGraphicsEndImageContext();
    }
    return image;
}

#pragma mark - Setup

- (UILabel *)newLabelWithFrame:(CGRect)frame font:(UIFont *)font alignment:(NSTextAlignment)alignment {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.font = font;
    label.textAlignment = alignment;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.alpha = 0.0f;
    return label;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }

    self.windowLevel = UIWindowLevelStatusBar + 1;
    self.backgroundColor = [UIColor clearColor];
    self.opaque = NO;
    self.userInteractionEnabled = YES;
    _mode = DIModeCompact;
    _expanded = NO;
    _isPlaying = NO;
    _hasMedia = NO;

    _pillView = [[UIView alloc] initWithFrame:[self compactFrame]];
    _pillView.backgroundColor = [UIColor blackColor];
    _pillView.layer.cornerRadius = 10.0f;
    _pillView.layer.borderWidth = 0.5f;
    _pillView.layer.borderColor = [[UIColor colorWithWhite:1.0f alpha:0.10f] CGColor];
    _pillView.layer.shadowColor = [[UIColor blackColor] CGColor];
    _pillView.layer.shadowOpacity = 0.28f;
    _pillView.layer.shadowRadius = 6.0f;
    _pillView.layer.shadowOffset = CGSizeMake(0.0f, 2.0f);
    _pillView.userInteractionEnabled = YES;
    [self addSubview:_pillView];

    /* Expanded-content layout is fixed against the 260x52 expanded pill;
     * everything is faded out while compact. */
    _batteryIconView = [[UIImageView alloc] initWithFrame:CGRectMake(66.0f, 14.0f, 18.0f, 24.0f)];
    _batteryIconView.image = [[self class] boltImage];
    _batteryIconView.alpha = 0.0f;
    [_pillView addSubview:_batteryIconView];

    _batteryLabel = [self newLabelWithFrame:CGRectMake(92.0f, 0.0f, 104.0f, 52.0f)
                                    font:[UIFont boldSystemFontOfSize:19.0f]
                               alignment:NSTextAlignmentLeft];
    [_pillView addSubview:_batteryLabel];

    _titleLabel = [self newLabelWithFrame:CGRectMake(18.0f, 4.0f, 178.0f, 44.0f)
                                  font:[UIFont boldSystemFontOfSize:14.0f]
                             alignment:NSTextAlignmentLeft];
    _titleLabel.numberOfLines = 2;
    [_pillView addSubview:_titleLabel];

    _playPauseButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _playPauseButton.frame = CGRectMake(206.0f, 6.0f, 40.0f, 40.0f);
    _playPauseButton.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.13f];
    _playPauseButton.layer.cornerRadius = 20.0f;
    _playPauseButton.layer.masksToBounds = YES;
    _playPauseButton.alpha = 0.0f;
    _playPauseButton.enabled = NO;
    _playPauseButton.accessibilityLabel = @"Lecture / pause";
    [_playPauseButton setImage:[[self class] playImage] forState:UIControlStateNormal];
    [_playPauseButton addTarget:self
                         action:@selector(playPauseTapped:)
               forControlEvents:UIControlEventTouchUpInside];
    [_pillView addSubview:_playPauseButton];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(pillTapped:)];
    tap.delegate = self;
    [_pillView addGestureRecognizer:tap];
    [tap release];

    /* Battery: UIDevice only reports state/level once monitoring is on. */
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self
               selector:@selector(batteryStateChanged:)
                   name:UIDeviceBatteryStateDidChangeNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(batteryLevelChanged:)
                   name:UIDeviceBatteryLevelDidChangeNotification
                 object:nil];

    /* Media: iPodMusicPlayer is the iOS 6/7 API (systemMusicPlayer is iOS 8+).
     * SBMediaNowPlayingChangedNotification additionally covers third-party
     * audio apps through SpringBoard itself. */
    _musicPlayer = [[MPMusicPlayerController iPodMusicPlayer] retain];
    [center addObserver:self
               selector:@selector(mediaNotification:)
                   name:MPMusicPlayerControllerNowPlayingItemDidChangeNotification
                 object:_musicPlayer];
    [center addObserver:self
               selector:@selector(mediaNotification:)
                   name:MPMusicPlayerControllerPlaybackStateDidChangeNotification
                 object:_musicPlayer];
    [_musicPlayer beginGeneratingPlaybackNotifications];

    [center addObserver:self
               selector:@selector(mediaNotification:)
                   name:@"SBMediaNowPlayingChangedNotification"
                 object:nil];

    [self updateBatteryLabel];
    [self updateMediaContent];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_collapseTimer invalidate];
    [_collapseTimer release];
    [_musicPlayer endGeneratingPlaybackNotifications];
    [_musicPlayer release];
    [_batteryIconView release];
    [_batteryLabel release];
    [_titleLabel release];
    [_playPauseButton release];
    [_pillView release];
    [super dealloc];
}

#pragma mark - Touch handling

/* The window covers the whole screen for positioning, but only the pill
 * itself may swallow touches; everything else falls through to SpringBoard
 * and the frontmost app. */
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (_pillView == nil || _pillView.hidden) {
        return NO;
    }
    CGRect pillFrame = _pillView.frame;
    return point.x >= pillFrame.origin.x &&
           point.x < pillFrame.origin.x + pillFrame.size.width &&
           point.y >= pillFrame.origin.y &&
           point.y < pillFrame.origin.y + pillFrame.size.height;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    /* A tap on the play/pause button must not also toggle the pill. */
    return ![touch.view isDescendantOfView:_playPauseButton];
}

- (void)pillTapped:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateRecognized) {
        return;
    }
    [self cancelCollapseTimer];
    if (_expanded) {
        [self collapse];
    } else {
        [self updateBatteryLabel];
        [self updateMediaContent];
        [self setExpanded:YES mode:DIModeManual];
    }
}

#pragma mark - Expansion

- (void)cancelCollapseTimer {
    [_collapseTimer invalidate];
    [_collapseTimer release];
    _collapseTimer = nil;
}

- (void)scheduleCollapseAfter:(NSTimeInterval)delay {
    [self cancelCollapseTimer];
    _collapseTimer = [[NSTimer scheduledTimerWithTimeInterval:delay
                                                        target:self
                                                      selector:@selector(collapseTimerFired:)
                                                      userInfo:nil
                                                       repeats:NO] retain];
}

- (void)collapseTimerFired:(NSTimer *)timer {
    [self cancelCollapseTimer];
    if (_mode == DIModeBattery && _isPlaying && _hasMedia) {
        /* The charging transient is over; hand the pill back to media. */
        [self setExpanded:YES mode:DIModeMedia];
    } else if (_mode == DIModeBattery || _mode == DIModeMedia) {
        [self collapse];
    }
}

- (void)collapse {
    [self cancelCollapseTimer];
    [self setExpanded:NO mode:DIModeCompact];
}

- (void)setExpanded:(BOOL)expanded mode:(DIMode)mode {
    _expanded = expanded;
    _mode = mode;

    BOOL showBattery = expanded && (mode == DIModeBattery || (mode == DIModeManual && !_hasMedia));
    BOOL showMedia = expanded && (mode == DIModeMedia || (mode == DIModeManual && _hasMedia));

    _playPauseButton.enabled = showMedia;

    CGRect targetFrame = expanded ? [self expandedFrame] : [self compactFrame];
    CGFloat targetRadius = expanded ? 22.0f : 10.0f;
    CGFloat batteryAlpha = showBattery ? 1.0f : 0.0f;
    CGFloat mediaAlpha = showMedia ? 1.0f : 0.0f;

    [UIView animateWithDuration:0.35
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseInOut |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         _pillView.frame = targetFrame;
                         _pillView.layer.cornerRadius = targetRadius;
                         _batteryIconView.alpha = batteryAlpha;
                         _batteryLabel.alpha = batteryAlpha;
                         _titleLabel.alpha = mediaAlpha;
                         _playPauseButton.alpha = mediaAlpha;
                     }
                     completion:nil];
}

#pragma mark - Battery

- (void)updateBatteryLabel {
    float level = [UIDevice currentDevice].batteryLevel;
    if (level < 0.0f) {
        _batteryLabel.text = @"--%";
    } else {
        int percent = (int)lroundf(level * 100.0f);
        if (percent < 0) percent = 0;
        if (percent > 100) percent = 100;
        _batteryLabel.text = [NSString stringWithFormat:@"%d%%", percent];
    }
}

- (void)showBattery {
    [self updateBatteryLabel];
    [self setExpanded:YES mode:DIModeBattery];
    [self scheduleCollapseAfter:3.0];
}

- (void)batteryStateChanged:(NSNotification *)notification {
    UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
    if (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull) {
        [self showBattery];
    } else if (_mode == DIModeBattery) {
        [self cancelCollapseTimer];
        if (_isPlaying && _hasMedia) {
            [self setExpanded:YES mode:DIModeMedia];
        } else {
            [self collapse];
        }
    }
}

- (void)batteryLevelChanged:(NSNotification *)notification {
    [self updateBatteryLabel];
}

#pragma mark - Media

- (id<DISBMediaController>)mediaController {
    Class controllerClass = NSClassFromString(@"SBMediaController");
    if (controllerClass != Nil &&
        [controllerClass respondsToSelector:@selector(sharedInstance)]) {
        return [controllerClass performSelector:@selector(sharedInstance)];
    }
    return nil;
}

- (void)updateMediaContent {
    id<DISBMediaController> controller = [self mediaController];
    id<DISBApplication> app = nil;
    NSString *appName = nil;
    NSString *appIdentifier = nil;
    if (controller != nil &&
        [controller respondsToSelector:@selector(nowPlayingApplication)]) {
        app = [controller nowPlayingApplication];
    }
    if (app != nil && [app respondsToSelector:@selector(displayName)]) {
        appName = [app displayName];
    }
    if (app != nil && [app respondsToSelector:@selector(bundleIdentifier)]) {
        appIdentifier = [app bundleIdentifier];
    }

    /* The iPodMusicPlayer title is only authoritative when the Music app
     * is the now-playing app; otherwise it may be a stale last track while
     * a third-party app is playing. */
    BOOL musicApp = (app == nil ||
                     [appIdentifier isEqualToString:@"com.apple.Music"] ||
                     [appIdentifier isEqualToString:@"com.apple.mobileipod"]);
    NSString *title = nil;
    if (musicApp) {
        MPMediaItem *item = [_musicPlayer nowPlayingItem];
        if (item != nil) {
            title = [item valueForProperty:MPMediaItemPropertyTitle];
        }
    }
    if (title == nil || [title length] == 0) {
        title = appName;
    }
    if (title == nil || [title length] == 0) {
        title = appIdentifier;
    }

    _hasMedia = (title != nil && [title length] > 0);
    _titleLabel.text = _hasMedia ? title : @"DynamicIsland4S";

    if (controller != nil && [controller respondsToSelector:@selector(isPlaying)]) {
        _isPlaying = [controller isPlaying];
    } else {
        _isPlaying = ([_musicPlayer playbackState] == MPMusicPlaybackStatePlaying);
    }

    [_playPauseButton setImage:(_isPlaying ? [[self class] pauseImage]
                                           : [[self class] playImage])
                      forState:UIControlStateNormal];
}

- (void)handleMediaChange {
    [self updateMediaContent];

    if (_isPlaying && _hasMedia) {
        if (_mode == DIModeBattery && _expanded) {
            /* Let the 3-second charging transient finish; its timer
             * hands the pill back to media. */
            return;
        }
        [self cancelCollapseTimer];
        if (_mode != DIModeManual) {
            [self setExpanded:YES mode:DIModeMedia];
        } else if (_expanded) {
            /* Refresh which content the manually opened pill shows. */
            [self setExpanded:YES mode:DIModeManual];
        }
    } else if (_mode == DIModeMedia) {
        /* Playback paused/stopped: keep the button reachable briefly,
         * then return to the compact pill. */
        [self scheduleCollapseAfter:3.0];
    }
}

- (void)mediaNotification:(NSNotification *)notification {
    [self handleMediaChange];
}

- (void)playPauseTapped:(id)sender {
    id<DISBMediaController> controller = [self mediaController];
    if (controller != nil && [controller respondsToSelector:@selector(togglePlayPause)]) {
        [controller togglePlayPause];
    } else if ([_musicPlayer playbackState] == MPMusicPlaybackStatePlaying) {
        [_musicPlayer pause];
    } else {
        [_musicPlayer play];
    }

    /* Optimistic icon flip; the media notifications reconcile it. */
    _isPlaying = !_isPlaying;
    [_playPauseButton setImage:(_isPlaying ? [[self class] pauseImage]
                                           : [[self class] playImage])
                      forState:UIControlStateNormal];

    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(updateMediaContent)
                                               object:nil];
    [self performSelector:@selector(updateMediaContent)
               withObject:nil
               afterDelay:0.4];
}

@end

static DIWindow *diWindow = nil;

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;

    if (diWindow == nil) {
        diWindow = [[DIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    }
    diWindow.windowLevel = UIWindowLevelStatusBar + 1;
    diWindow.hidden = NO;
}

%end
