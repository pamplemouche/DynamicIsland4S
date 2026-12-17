#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>
#import <math.h>

/*
 * DynamicIsland4S 1.1
 *
 * A deliberately small, legacy-safe Dynamic Island for the iPhone 4S:
 * armv7 only, iOS 6.1.3 / 7.1.2, 320x480 points, no iOS 8+ API.
 * Manual retain/release is used so the code does not depend on ARC
 * runtime behaviour in SpringBoard on iOS 6.
 *
 * The pill does not sit on screen permanently: it retracts into a mini
 * bubble peeking from the top edge. Swipe down from the bubble (or tap
 * it) to pull the island back out; swipe up on the pill to tuck it away.
 * Battery and media events pop it out briefly, then it retracts again.
 *
 * Home-screen layout: when the island is out, the icon grid's top inset
 * grows by the island's overlap (SBRootIconListView -topIconInset), so
 * the first row of apps slides down instead of hiding under the pill;
 * retracting into the bubble restores the stock layout.
 *
 * Cylinder compatibility: Cylinder animates icon views during
 * horizontal page scrolls. This tweak never transforms icon views and
 * its pan gesture only begins for vertical movement, so page swipes are
 * never intercepted; the top-inset hook only changes where the grid
 * starts, which composes with Cylinder's per-icon transforms.
 */

/* Extra top inset applied to the home-screen icon grid (see the
 * SBRootIconListView hook at the bottom of this file). */
static CGFloat diExtraTopInset = 0.0f;

typedef enum {
    DIStateBubble = 0,
    DIStateCompact,
    DIStateExpanded
} DIState;

typedef enum {
    DIModeBattery = 0,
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
    NSTimer *_autoHideTimer;
    DIState _state;
    DIMode _mode;
    BOOL _isPlaying;
    BOOL _hasMedia;
    BOOL _isCharging;
    BOOL _dragging;
    CGFloat _extraTopInset;
    BOOL _statusBarHidden;
}

@property (nonatomic, retain) UIView *pillView;

- (void)showBattery;
- (void)handleMediaChange;
- (void)retractToBubble;
- (void)setState:(DIState)state mode:(DIMode)mode;
- (void)updateVisibility;
- (void)setStatusBarHiddenFlag:(BOOL)hidden;
@end

@implementation DIWindow

@synthesize pillView = _pillView;

#pragma mark - Dynamic layout

/* Everything is derived from the current bounds, so the island adapts
 * when the screen size or orientation changes instead of assuming a
 * fixed 320pt-wide portrait layout. CGRectGetWidth/CGRectContainsPoint
 * are external CoreGraphics symbols in the 7.1 SDK and CoreGraphics is
 * not linked here, so the geometry is computed directly. */

- (CGFloat)screenWidth {
    CGFloat width = self.bounds.size.width;
    return width > 0.0f ? width : 320.0f;
}

- (CGFloat)topY {
    CGFloat statusBarHeight =
        [UIApplication sharedApplication].statusBarFrame.size.height;
    if (statusBarHeight <= 0.0f || statusBarHeight > 40.0f) {
        statusBarHeight = 20.0f;
    }
    /* Sit inside the status bar band, nudged down 2pt like a real island. */
    return statusBarHeight > 20.0f ? 2.0f : 1.0f;
}

- (CGRect)frameForState:(DIState)state {
    CGFloat width = self.screenWidth;
    CGFloat pillWidth;
    CGFloat pillHeight;
    CGFloat y;

    switch (state) {
        case DIStateBubble:
            /* Resting island: always the photo size. */
            pillWidth = 96.0f;
            pillHeight = 20.0f;
            y = [self topY];
            break;
        case DIStateCompact:
            /* Mini animation: grows sideways only. */
            pillWidth = 168.0f;
            pillHeight = 20.0f;
            y = [self topY];
            break;
        case DIStateExpanded:
        default:
            /* 260pt on the 4S, narrower on a narrower screen, capped so
             * it never touches the edges. */
            pillWidth = width - 60.0f;
            if (pillWidth > 260.0f) pillWidth = 260.0f;
            if (pillWidth < 200.0f) pillWidth = 200.0f;
            pillHeight = 52.0f;
            y = [self topY];
            break;
    }

    return CGRectMake((width - pillWidth) / 2.0f, y, pillWidth, pillHeight);
}

- (CGFloat)cornerRadiusForState:(DIState)state {
    switch (state) {
        case DIStateBubble:   return 10.0f;
        case DIStateCompact:  return 10.0f;
        case DIStateExpanded:
        default:              return 22.0f;
    }
}

/* Lay the expanded content out against the pill's current size, so a
 * narrower/wider island still centres the battery readout and keeps the
 * play/pause button pinned to the trailing edge. */
- (void)layoutPillContent {
    CGRect bounds = _pillView.bounds;
    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;


    CGFloat batteryGroupWidth = 18.0f + 8.0f + 64.0f;
    CGFloat batteryX = (width - batteryGroupWidth) / 2.0f;
    _batteryIconView.frame = CGRectMake(batteryX, (height - 24.0f) / 2.0f,
                                        18.0f, 24.0f);
    _batteryLabel.frame = CGRectMake(batteryX + 26.0f, 0.0f, 64.0f, height);

    _playPauseButton.frame = CGRectMake(width - 54.0f, (height - 40.0f) / 2.0f,
                                        40.0f, 40.0f);
    _titleLabel.frame = CGRectMake(18.0f, 4.0f,
                                   width - 54.0f - 26.0f, height - 8.0f);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateVisibility];
    if (_pillView != nil && !_dragging && !_pillView.hidden) {
        _pillView.frame = [self frameForState:_state];
        [self layoutPillContent];
    }
}

- (void)orientationChanged:(NSNotification *)notification {
    [self updateVisibility];
    if (YES) {
        [UIView animateWithDuration:0.3
                         animations:^{
                             _pillView.frame = [self frameForState:_state];
                             [self layoutPillContent];
                         }];
    }
}

- (void)setStatusBarHiddenFlag:(BOOL)hidden {
    _statusBarHidden = hidden;
    [self updateVisibility];
}

/* Noam wants the island always visible, including fullscreen
 * games and landscape. Never hide it; layoutSubviews recentres
 * it from current bounds on rotation. */
- (void)updateVisibility {
    _pillView.hidden = NO;
    self.hidden = NO;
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

- (UILabel *)newLabelWithFont:(UIFont *)font alignment:(NSTextAlignment)alignment {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 0.0f, 0.0f)];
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
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                            UIViewAutoresizingFlexibleHeight;
    _state = DIStateBubble;
    _mode = DIModeManual;
    _isPlaying = NO;
    _hasMedia = NO;
    _isCharging = NO;
    _dragging = NO;

    _pillView = [[UIView alloc] initWithFrame:[self frameForState:DIStateBubble]];
    _pillView.backgroundColor = [UIColor blackColor];
    _pillView.layer.cornerRadius = [self cornerRadiusForState:DIStateBubble];
    /* Visible outline: the black pill must detach from the black
     * bezel/frame of the phone, like Apple's island edge highlight. */
    _pillView.layer.borderWidth = 1.0f;
    _pillView.layer.borderColor = [[UIColor colorWithWhite:1.0f alpha:0.38f] CGColor];
    _pillView.layer.shadowColor = [[UIColor blackColor] CGColor];
    _pillView.layer.shadowOpacity = 0.45f;
    _pillView.layer.shadowRadius = 8.0f;
    _pillView.layer.shadowOffset = CGSizeMake(0.0f, 2.0f);
    _pillView.userInteractionEnabled = YES;
    [self addSubview:_pillView];


    _batteryIconView = [[UIImageView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 0.0f, 0.0f)];
    _batteryIconView.image = [[self class] boltImage];
    _batteryIconView.alpha = 0.0f;
    [_pillView addSubview:_batteryIconView];

    _batteryLabel = [self newLabelWithFont:[UIFont boldSystemFontOfSize:15.0f]
                                 alignment:NSTextAlignmentLeft];
    [_pillView addSubview:_batteryLabel];

    _titleLabel = [self newLabelWithFont:[UIFont boldSystemFontOfSize:14.0f]
                               alignment:NSTextAlignmentLeft];
    _titleLabel.numberOfLines = 2;
    [_pillView addSubview:_titleLabel];

    _playPauseButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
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

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(pillPanned:)];
    pan.delegate = self;
    pan.maximumNumberOfTouches = 1;
    [_pillView addGestureRecognizer:pan];
    [pan release];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self
               selector:@selector(orientationChanged:)
                   name:UIApplicationDidChangeStatusBarOrientationNotification
                 object:nil];

    /* Battery: UIDevice only reports state/level once monitoring is on. */
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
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

    [self layoutPillContent];
    [self updateBatteryLabel];
    [self updateMediaContent];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_autoHideTimer invalidate];
    [_autoHideTimer release];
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
 * (plus a slightly larger grab area around the retracted bubble, so the
 * swipe-down is easy to catch) may swallow touches; everything else
 * falls through to SpringBoard and the frontmost app. */
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (_pillView == nil || _pillView.hidden || self.hidden) {
        return NO;
    }
    CGRect hitFrame = _pillView.frame;
    if (_state == DIStateBubble) {
        CGFloat width = self.screenWidth;
        hitFrame = CGRectMake((width - 110.0f) / 2.0f, 0.0f, 110.0f, 32.0f);
    } else {
        hitFrame.origin.x -= 6.0f;
        hitFrame.origin.y -= 4.0f;
        hitFrame.size.width += 12.0f;
        hitFrame.size.height += 8.0f;
    }
    return point.x >= hitFrame.origin.x &&
           point.x < hitFrame.origin.x + hitFrame.size.width &&
           point.y >= hitFrame.origin.y &&
           point.y < hitFrame.origin.y + hitFrame.size.height;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    /* A tap on the play/pause button must not also toggle the pill. */
    return ![touch.view isDescendantOfView:_playPauseButton];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        /* Vertical pulls only. A horizontal swipe is a home-screen page
         * change — Cylinder's territory — and must pass untouched. */
        CGPoint translation =
            [(UIPanGestureRecognizer *)gestureRecognizer translationInView:_pillView];
        return fabsf(translation.y) > fabsf(translation.x);
    }
    return YES;
}

- (void)pillTapped:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateRecognized) {
        return;
    }
    [self updateMediaContent];
    /* Empty island is not tappable: no media, no action.
     * Battery mini only appears on a real plug event. */
    if (!_hasMedia) return;
    [self cancelAutoHideTimer];
    if (_state == DIStateExpanded) {
        [self setState:DIStateCompact mode:DIModeMedia];
        [self scheduleAutoHideAfter:3.0];
    } else {
        [self setState:DIStateExpanded mode:DIModeManual];
        [self scheduleAutoHideAfter:6.0];
    }
}

- (void)pillPanned:(UIPanGestureRecognizer *)recognizer {
    CGPoint translation = [recognizer translationInView:self];
    CGPoint velocity = [recognizer velocityInView:self];

    if (recognizer.state == UIGestureRecognizerStateBegan) {
        _dragging = YES;
        [self cancelAutoHideTimer];
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        /* The pill follows the finger, clamped to a short travel. */
        CGRect frame = [self frameForState:_state];
        CGFloat offset = translation.y;
        if (offset > 44.0f) offset = 44.0f;
        if (offset < -44.0f) offset = -44.0f;
        frame.origin.y += offset;
        _pillView.frame = frame;
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled) {
        _dragging = NO;
        BOOL pulledDown = translation.y > 24.0f || velocity.y > 350.0f;
        BOOL pushedUp = translation.y < -24.0f || velocity.y < -350.0f;

        if (pulledDown && _state != DIStateExpanded) {
            [self updateMediaContent];
            if (_hasMedia) {
                [self setState:DIStateExpanded mode:DIModeMedia];
                [self scheduleAutoHideAfter:6.0];
            } else {
                /* Nothing on the island: swipe does nothing. */
                [self setState:DIStateBubble mode:_mode];
            }
        } else if (pushedUp && _state != DIStateBubble) {
            [self retractToBubble];
        } else {
            /* Not enough travel: spring back to the current state. */
            [self setState:_state mode:_mode];
            if (_state != DIStateBubble) {
                [self scheduleAutoHideAfter:4.0];
            }
        }
    }
}

#pragma mark - State machine

- (void)cancelAutoHideTimer {
    [_autoHideTimer invalidate];
    [_autoHideTimer release];
    _autoHideTimer = nil;
}

- (void)scheduleAutoHideAfter:(NSTimeInterval)delay {
    [self cancelAutoHideTimer];
    _autoHideTimer = [[NSTimer scheduledTimerWithTimeInterval:delay
                                                        target:self
                                                      selector:@selector(autoHideTimerFired:)
                                                      userInfo:nil
                                                       repeats:NO] retain];
}

- (void)autoHideTimerFired:(NSTimer *)timer {
    [self cancelAutoHideTimer];
    if (_mode == DIModeBattery && _isPlaying && _hasMedia &&
        _state == DIStateCompact) {
        /* Charging transient over, music still playing: show media
         * briefly, then retract. */
        [self setState:DIStateCompact mode:DIModeMedia];
        [self scheduleAutoHideAfter:4.0];
    } else {
        [self retractToBubble];
    }
}

- (void)retractToBubble {
    [self cancelAutoHideTimer];
    [self setState:DIStateBubble mode:_mode];
}

/* Extra top inset the icon grid needs so apps do not slide under the
 * island: the expanded pill reaches ~54pt, the status bar covers 20pt,
 * so the grid moves down by the difference. The bubble overlaps nothing. */
- (CGFloat)extraTopInsetForState:(DIState)state {
    switch (state) {
        case DIStateExpanded: return 36.0f;
        case DIStateCompact:  return 6.0f;
        case DIStateBubble:
        default:              return 0.0f;
    }
}

- (void)relayoutIconListsInView:(UIView *)view {
    Class listClass = NSClassFromString(@"SBRootIconListView");
    if (listClass != Nil && [view isKindOfClass:listClass]) {
        if ([view respondsToSelector:@selector(layoutIconsNow)]) {
            [view performSelector:@selector(layoutIconsNow)];
        } else {
            [view setNeedsLayout];
        }
    }
    for (UIView *subview in [view subviews]) {
        [self relayoutIconListsInView:subview];
    }
}

- (void)applyIconLayoutForState:(DIState)state {
    CGFloat extra = [self extraTopInsetForState:state];
    if (extra == _extraTopInset) {
        return;
    }
    _extraTopInset = extra;
    diExtraTopInset = extra;
    for (UIWindow *window in [[UIApplication sharedApplication] windows]) {
        if (window == self) {
            continue;
        }
        [self relayoutIconListsInView:window];
    }
}

- (void)setState:(DIState)state mode:(DIMode)mode {
    _state = state;
    _mode = mode;

    BOOL expanded = (state == DIStateExpanded);
    BOOL mini = (state == DIStateCompact);
    BOOL showBattery = (expanded || mini) &&
        (mode == DIModeBattery || (mode == DIModeManual && !_hasMedia));
    BOOL showMedia = (expanded || mini) &&
        (mode == DIModeMedia || (mode == DIModeManual && _hasMedia));

    _playPauseButton.enabled = showMedia;

    CGRect targetFrame = [self frameForState:state];
    CGFloat targetRadius = [self cornerRadiusForState:state];
    CGFloat batteryAlpha = showBattery ? 1.0f : 0.0f;
    CGFloat mediaAlpha = showMedia ? 1.0f : 0.0f;

    [self updateVisibility];

    /* Apple-like spring: fast ease-out with a slight overshoot,
     * then settle. iOS 6 has no spring API, so overshoot the frame
     * by 4% first, then land on the exact target. */
    CGRect overshootFrame = targetFrame;
    if (state != DIStateBubble) {
        CGFloat dw = targetFrame.size.width * 0.04f;
        CGFloat dh = targetFrame.size.height * 0.06f;
        overshootFrame = CGRectMake(targetFrame.origin.x - dw / 2.0f,
                                    targetFrame.origin.y,
                                    targetFrame.size.width + dw,
                                    targetFrame.size.height + dh);
    }
    [UIView animateWithDuration:0.30
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         [self applyIconLayoutForState:state];
                         _pillView.frame = overshootFrame;
                         _pillView.layer.cornerRadius = targetRadius;
                         [self layoutPillContent];
                         _batteryIconView.alpha = batteryAlpha;
                         _batteryLabel.alpha = batteryAlpha;
                         _titleLabel.alpha = mediaAlpha;
                         _playPauseButton.alpha = mediaAlpha;
                     }
                     completion:^(BOOL finished) {
                         if (!finished) return;
                         [UIView animateWithDuration:0.22
                                               delay:0.0
                                             options:UIViewAnimationOptionCurveEaseInOut |
                                                     UIViewAnimationOptionBeginFromCurrentState
                                          animations:^{
                                              _pillView.frame = targetFrame;
                                              [self layoutPillContent];
                                          }
                                          completion:nil];
                     }];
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
    [self setState:DIStateCompact mode:DIModeBattery];
    [self scheduleAutoHideAfter:3.0];
}

- (void)batteryStateChanged:(NSNotification *)notification {
    UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
    _isCharging = (state == UIDeviceBatteryStateCharging ||
                   state == UIDeviceBatteryStateFull);
    if (_isCharging) {
        [self showBattery];
    } else if (_mode == DIModeBattery && _state == DIStateCompact) {
        [self cancelAutoHideTimer];
        if (_isPlaying && _hasMedia) {
            [self setState:DIStateCompact mode:DIModeMedia];
            [self scheduleAutoHideAfter:4.0];
        } else {
            [self retractToBubble];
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
    BOOL wasPlaying = _isPlaying;
    [self updateMediaContent];

    if (_isPlaying && _hasMedia) {
        if (_mode == DIModeBattery && _state == DIStateCompact) {
            /* Let the 3-second charging transient finish; its timer
             * hands the pill back to media. */
            return;
        }
        if (_mode == DIModeManual && _state == DIStateExpanded) {
            /* Already open by hand: just refresh the content. */
            [self setState:DIStateExpanded mode:DIModeManual];
            return;
        }
        /* Playback started or track changed: pop out, then retract. */
        [self setState:DIStateCompact mode:DIModeMedia];
        [self scheduleAutoHideAfter:4.0];
    } else if (wasPlaying && _mode == DIModeMedia) {
        /* Playback paused/stopped: keep the button reachable briefly,
         * then retract into the bubble. */
        [self setState:DIStateCompact mode:DIModeMedia];
        [self scheduleAutoHideAfter:3.0];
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
    [self scheduleAutoHideAfter:4.0];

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
    /* Loaded in every UIKit process for the status-bar layout;
       the island window itself is SpringBoard-only. */
    if (![[[NSProcessInfo processInfo] processName]
            isEqualToString:@"SpringBoard"])
        return;

    if (diWindow == nil) {
        diWindow = [[DIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    }
    diWindow.windowLevel = UIWindowLevelStatusBar + 1;
    diWindow.hidden = NO;
    [diWindow updateVisibility];
}

%end


/* Native status bar layout (iOS 7.1.2 classes verified against
 * libstatusbar / runtime headers): UIStatusBarForegroundView holds
 * UIStatusBarItemView subclasses. Move native time far left, delete
 * service ("Aucune SIM") width, pack signal/data/tethering icons
 * right after time, keep battery at right. Pill rest x=112..208. */
static BOOL diIsClass(UIView *v, NSString *name) {
    Class c = NSClassFromString(name);
    return c != Nil && [v isKindOfClass:c];
}
static BOOL diLayingOutStatusBar = NO;
static void diCollectStatusItems(UIView *root, UIView *v,
    NSMutableArray *found, int depth) {
    if (v == nil || depth > 4) return;
    for (UIView *sub in [v subviews]) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls hasPrefix:@"UIStatusBar"] &&
            [cls hasSuffix:@"ItemView"])
            [found addObject:sub];
        else
            diCollectStatusItems(root, sub, found, depth + 1);
    }
}
static CGRect diFrameInForeground(UIView *foreground, UIView *v,
    CGFloat x, CGFloat width) {
    CGRect f = v.frame;
    f.size.width = width;
    if (f.size.height <= 0.0f || f.size.height > 20.0f)
        f.size.height = 20.0f;
    f.origin.x = x; f.origin.y = 0.0f;
    if (v.superview != nil && v.superview != foreground)
        f.origin = [foreground convertPoint:f.origin
            toView:v.superview];
    return f;
}
static void diLayoutStatusBar(UIView *foreground) {
    if (diLayingOutStatusBar) return;
    diLayingOutStatusBar = YES;
    @try {
        if (foreground == nil) {
            diLayingOutStatusBar = NO; return;
        }
        /* Landscape foreground is 480 wide: pill recentres to
           x=192..288, left block may use up to x=188. Portrait
           cap stays 108 (pill x=112). */
        CGFloat cap = foreground.bounds.size.width > 340.0f
            ? 188.0f : 108.0f;
        NSMutableArray *items = [NSMutableArray array];
        diCollectStatusItems(foreground, foreground, items, 0);
        NSMutableArray *timeViews = [NSMutableArray array];
        NSMutableArray *icons = [NSMutableArray array];
        for (UIView *v in items) {
            if (diIsClass(v, @"UIStatusBarServiceItemView")) {
                v.hidden = YES; v.alpha = 0.0f;
                v.frame = diFrameInForeground(foreground, v,
                    0.0f, 0.0f);
            } else if (diIsClass(v, @"UIStatusBarTimeItemView")) {
                [timeViews addObject:v];
            } else if (diIsClass(v, @"UIStatusBarSignalStrengthItemView") ||
                       diIsClass(v, @"UIStatusBarDataNetworkItemView") ||
                       diIsClass(v, @"UIStatusBarTetheringItemView") ||
                       diIsClass(v, @"UIStatusBarBluetoothItemView") ||
                       diIsClass(v, @"UIStatusBarLocationItemView") ||
                       diIsClass(v, @"UIStatusBarAirPlayItemView") ||
                       diIsClass(v, @"UIStatusBarRotationLockItemView")) {
                if (!v.hidden && v.frame.size.width > 0.0f)
                    [icons addObject:v];
            }
        }
        if ([timeViews count] > 0) {
            UIView *timeView = [timeViews objectAtIndex:0];
            /* SpringBoard can carry several time items (home,
               lock, NC); forcing only the last left the visible
               one centred under the pill. Force every one, plus
               ancestors: a hidden/clipping ancestor in SpringBoard
               made the clock vanish while apps were fine. */
            for (UIView *tv in timeViews) {
                CGFloat w = tv.frame.size.width;
                if (w < 44.0f) w = 44.0f;
                if (w > 64.0f) w = 64.0f;
                tv.hidden = NO; tv.alpha = 1.0f;
                tv.clipsToBounds = NO;
                tv.frame = diFrameInForeground(foreground, tv, 6.0f, w);
                UIView *anc = tv.superview;
                while (anc != nil && anc != foreground) {
                    anc.hidden = NO; anc.alpha = 1.0f;
                    anc.clipsToBounds = NO;
                    anc = anc.superview;
                }
                if (tv.superview != nil)
                    [tv.superview bringSubviewToFront:tv];
                [tv setNeedsDisplay];
            }
            /* Keep real width, floor 44 so HH:mm never clips,
               never hidden, never transparent. */
            CGFloat tw = timeView.frame.size.width;
            if (tw < 44.0f) tw = 44.0f;
            if (tw > 64.0f) tw = 64.0f;
            CGFloat x = 6.0f + tw + 4.0f;
            NSArray *sorted = [icons sortedArrayUsingComparator:
                ^NSComparisonResult(UIView *a, UIView *b) {
                    if (a.frame.origin.x < b.frame.origin.x)
                        return NSOrderedAscending;
                    if (a.frame.origin.x > b.frame.origin.x)
                        return NSOrderedDescending;
                    return NSOrderedSame;
                }];
            for (UIView *v in sorted) {
                CGFloat w = v.frame.size.width;
                if (x + w > cap) { v.hidden = YES; continue; }
                v.hidden = NO; v.alpha = 1.0f;
                v.frame = diFrameInForeground(foreground, v, x, w);
                x += w + 3.0f;
            }
        }
    } @catch (NSException *e) {}
    diLayingOutStatusBar = NO;
}

@interface UIStatusBarForegroundView : UIView
@end
%hook UIStatusBarForegroundView
- (void)layoutSubviews {
    %orig;
    diLayoutStatusBar(self);
}
%end

/* The native clock must never be hidden by the system layout in
   SpringBoard (it was, while apps were fine). */
@interface UIStatusBarTimeItemView : UIView
@end
%hook UIStatusBarTimeItemView
- (void)setHidden:(BOOL)hidden { %orig(NO); }
- (void)setAlpha:(CGFloat)alpha { %orig(1.0f); }
- (void)layoutSubviews {
    %orig;
    @try {
        UIView *anc = self.superview;
        while (anc != nil &&
               !diIsClass(anc, @"UIStatusBarForegroundView"))
            anc = anc.superview;
        if (anc != nil) diLayoutStatusBar(anc);
    } @catch (NSException *e) {}
}
%end

/* Push the home-screen icon grid down while the island is out, so the
 * first row of apps is never covered by the pill. Only the grid origin
 * moves; icon views themselves are untouched (Cylinder-safe). */
%hook SBRootIconListView

- (float)topIconInset {
    return %orig + (float)diExtraTopInset;
}

%end
