#import "HRGestureMoviePlayerViewController.h"
#import "HRBackgroundAudio.h"
#import "HRSubtitles.h"
#import <QuartzCore/QuartzCore.h>

// Как часто сообщать место просмотра
static const NSTimeInterval kPositionReportInterval = 30.0;
// Плеер переходит к ближайшему опорному кадру, поэтому точного совпадения не ждём
static const NSTimeInterval kStartPositionTolerance = 15.0;
static const NSTimeInterval kStartPositionRetryInterval = 4.0;
static const NSInteger kStartPositionMaxAttempts = 3;

// Шкалы яркости и громкости по краям экрана
static const NSInteger kScaleIconTag = 1;

typedef struct {
    CGFloat width;
    CGFloat margin;       // отступ от края экрана
    CGFloat labelHeight;  // число сверху
    CGFloat fontSize;
    CGFloat iconSize;     // значок снизу
    CGFloat trackHeight;
    CGFloat thumbSize;
    CGFloat maxSwipe;     // самый длинный свайп от 0 до 100%
    CGFloat extraHeight;  // всё, кроме ползунка: число, значок и отступы
} HRScaleMetrics;

static HRScaleMetrics HRCurrentScaleMetrics(void)
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    HRScaleMetrics metrics;
    metrics.width       = isPad ? 68.0f : 44.0f;
    metrics.margin      = isPad ? 18.0f : 8.0f;
    metrics.labelHeight = isPad ? 24.0f : 16.0f;
    metrics.fontSize    = isPad ? 20.0f : 12.0f;
    metrics.iconSize    = isPad ? 38.0f : 24.0f;
    metrics.trackHeight = isPad ? 8.0f : 4.0f;
    metrics.thumbSize   = isPad ? 30.0f : 16.0f;
    metrics.maxSwipe    = isPad ? 320.0f : 255.0f;
    metrics.extraHeight = metrics.labelHeight + metrics.iconSize + 22.0f;
    return metrics;
}

static NSString * const kSubtitlesEnabledKey = @"HR_SUBTITLES_ENABLED";
static const NSTimeInterval kSubtitleInterval = 0.2;

// Масштаб видео: 1 — картинка целиком
static const CGFloat kMaxVideoZoom = 3.0f;
static const CGFloat kZoomSnapDistance = 0.04f; // рядом с масштабом «без полос» прилипаем к нему

// Белый текст с чёрной обводкой: читается на любом фоне
@interface HROutlinedLabel : UILabel
@end

@implementation HROutlinedLabel

- (void)drawTextInRect:(CGRect)rect
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(ctx, self.font.pointSize / 6.0f);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    
    CGContextSetTextDrawingMode(ctx, kCGTextStroke);
    self.textColor = [UIColor blackColor];
    [super drawTextInRect:rect];
    
    CGContextSetTextDrawingMode(ctx, kCGTextFill);
    self.textColor = [UIColor whiteColor];
    [super drawTextInRect:rect];
}

@end

@interface HRGestureMoviePlayerViewController () <UIGestureRecognizerDelegate>

@property (nonatomic, strong) UIView *overlayContainer;
@property (nonatomic, strong) UIView *gestureCatcherView;

@property (nonatomic, strong) UIView *loadingContainer;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UILabel *lblLoadingText;

// Элементы индикации перемотки
@property (nonatomic, strong) UIView *scrubbingIndicatorView;
@property (nonatomic, strong) UIImageView *scrubbingDirectionIcon;
@property (nonatomic, strong) UILabel *lblScrubbingTime;

@property (nonatomic, strong) UIView *topHUDBar;
@property (nonatomic, strong) UIButton *btnBack;
@property (nonatomic, strong) UILabel *lblCurrentTime;
@property (nonatomic, strong) UISlider *timelineSlider;
@property (nonatomic, strong) UILabel *lblRemainingTime;
@property (nonatomic, strong) UIButton *btnFullscreen;

@property (nonatomic, strong) UIView *cardPlayback;
@property (nonatomic, strong) UIButton *btnStepBack30;
@property (nonatomic, strong) UIButton *btnPreviousTrack;
@property (nonatomic, strong) UIButton *btnPlayPause;
@property (nonatomic, strong) UIButton *btnNextTrack;
@property (nonatomic, strong) UIButton *btnStepForward30;

// Слева яркость, справа громкость
@property (nonatomic, strong) UIView *brightnessScale;
@property (nonatomic, strong) UISlider *brightnessSlider;
@property (nonatomic, strong) UILabel *brightnessValueLabel;
@property (nonatomic, strong) UIView *volumeScale;
@property (nonatomic, strong) UISlider *volumeSlider;
@property (nonatomic, strong) UILabel *volumeValueLabel;

@property (nonatomic, strong) MPVolumeView *systemVolumeInterceptor;
@property (nonatomic, strong) NSTimer *playbackSyncTimer;
@property (nonatomic, strong) NSTimer *autoHideHUDTimer;
@property (nonatomic, assign) BOOL isHUDVisible;

// Кэш графики для снижения нагрузки на CPU
@property (nonatomic, strong) UIImage *cachedPlayImage;
@property (nonatomic, strong) UIImage *cachedPauseImage;
@property (nonatomic, assign) MPMoviePlaybackState lastRenderedPlaybackState;
@property (nonatomic, assign) BOOL wasPlayingBeforeDisappear;

// Последнее известное место текущего видео
@property (nonatomic, assign) NSTimeInterval knownPosition;
@property (nonatomic, assign) NSTimeInterval knownDuration;
@property (nonatomic, assign) NSTimeInterval lastReportedPosition;
// После смены видео плеер может ещё отдавать время прежнего
@property (nonatomic, assign) BOOL waitsForNewVideo;
// Переход к startPosition: удаётся, только когда видео уже играет, поэтому проверяем и повторяем
@property (nonatomic, assign) NSInteger startAttempts;
@property (nonatomic, assign) NSTimeInterval lastStartAttemptTime;

// Масштаб двумя пальцами. Увеличивается videoZoomView, внутри которого лежит плеер
@property (nonatomic, strong) UIView *videoZoomView;
@property (nonatomic, strong) UILabel *zoomLabel;
@property (nonatomic, assign) CGFloat videoZoom;
@property (nonatomic, assign) CGFloat pinchInitialZoom;

// Субтитры. Файл загружается, только когда они включены
@property (nonatomic, strong) UIButton *btnSubtitles;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) NSURL *subtitlesURL;      // nil, если русских нет
@property (nonatomic, strong) HRSubtitles *subtitles;   // nil, пока не загружены
@property (nonatomic, strong) NSTimer *subtitleTimer;
@property (nonatomic, assign) BOOL subtitlesEnabled;
@property (nonatomic, assign) BOOL subtitlesLoading;
@property (nonatomic, assign) BOOL subtitlesFailed;
@property (nonatomic, assign) NSUInteger subtitlesGeneration;

// Переменные для жестов
@property (nonatomic, assign) BOOL isScrubbing;
@property (nonatomic, assign) BOOL isPanHorizontal;
@property (nonatomic, assign) BOOL isPanLeftHalf;
@property (nonatomic, assign) NSTimeInterval panInitialTime;
@property (nonatomic, assign) NSTimeInterval targetSeekTime;
@property (nonatomic, assign) CGFloat panLevel;         // яркость или громкость во время свайпа
@property (nonatomic, assign) CGFloat levelSwipeLength; // длина свайпа от 0 до 100%

@end

@implementation HRGestureMoviePlayerViewController

- (instancetype)initWithContentURL:(NSURL *)url
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _moviePlayer = [[MPMoviePlayerController alloc] initWithContentURL:url];
        _moviePlayer.controlStyle = MPMovieControlStyleNone;
        _moviePlayer.scalingMode = MPMovieScalingModeAspectFit;
        _lastRenderedPlaybackState = MPMoviePlaybackStateStopped;
        _wasPlayingBeforeDisappear = YES;
        _videoZoom = 1.0f;
        _subtitlesEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kSubtitlesEnabledKey];
    }
    return self;
}

- (void)dealloc
{
    [self stopTimers];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    
    if (_moviePlayer) {
        [_moviePlayer.view removeFromSuperview];
        _moviePlayer = nil;
    }
}

#pragma mark - Статус-бар и жизненный цикл

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [HRBackgroundAudio sharedAudio].videoPlayerVisible = YES;
    [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];
    
    if (self.wasPlayingBeforeDisappear) {
        [self.moviePlayer prepareToPlay];
        [self.moviePlayer play];
    }
    
    [self ensureOverlayOnTop];
    [self startSyncTimer];
    [self updateSubtitleTimer];
    [self updatePlaybackProgress];
    [self scheduleControlsHiding];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
    
    self.wasPlayingBeforeDisappear = (self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying);
    [self stopTimers];
    [self reportPosition];
    [self.moviePlayer pause];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation
{
    return toInterfaceOrientation != UIInterfaceOrientationPortraitUpsideDown;
}

- (NSUInteger)supportedInterfaceOrientations
{
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

#pragma mark - Жизненный цикл и Иерархия

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.isHUDVisible = YES;
    
    // Предварительное кэширование иконок кнопок
    self.cachedPlayImage = [self drawPlayIcon];
    self.cachedPauseImage = [self drawPauseIcon];
    
    // Размер и масштаб задаёт layoutVideo
    self.videoZoomView = [[UIView alloc] initWithFrame:self.view.bounds];
    [self.view addSubview:self.videoZoomView];
    
    self.moviePlayer.view.frame = self.videoZoomView.bounds;
    self.moviePlayer.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.videoZoomView addSubview:self.moviePlayer.view];
    
    self.overlayContainer = [[UIView alloc] initWithFrame:self.view.bounds];
    self.overlayContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.overlayContainer.backgroundColor = [UIColor clearColor];
    [self.view addSubview:self.overlayContainer];
    
    self.gestureCatcherView = [[UIView alloc] initWithFrame:self.overlayContainer.bounds];
    self.gestureCatcherView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.gestureCatcherView.backgroundColor = [UIColor clearColor];
    [self.overlayContainer addSubview:self.gestureCatcherView];
    
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleScreenTap:)];
    [self.gestureCatcherView addGestureRecognizer:tap];
    
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanGesture:)];
    pan.delegate = self;
    pan.maximumNumberOfTouches = 1; // два пальца меняют масштаб
    [self.gestureCatcherView addGestureRecognizer:pan];
    
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePinchGesture:)];
    [self.gestureCatcherView addGestureRecognizer:pinch];
    
    self.loadingContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 180, 100)];
    self.loadingContainer.center = CGPointMake(self.overlayContainer.bounds.size.width / 2.0f, self.overlayContainer.bounds.size.height / 2.0f);
    self.loadingContainer.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    self.loadingContainer.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.75f];
    self.loadingContainer.layer.cornerRadius = 12.0f;
    self.loadingContainer.alpha = 0.0f;
    [self.overlayContainer addSubview:self.loadingContainer];
    
    self.loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.loadingSpinner.center = CGPointMake(90, 40);
    self.loadingSpinner.hidesWhenStopped = YES;
    [self.loadingContainer addSubview:self.loadingSpinner];
    
    self.lblLoadingText = [[UILabel alloc] initWithFrame:CGRectMake(10, 65, 160, 25)];
    self.lblLoadingText.backgroundColor = [UIColor clearColor];
    self.lblLoadingText.textColor = [UIColor whiteColor];
    self.lblLoadingText.font = [UIFont boldSystemFontOfSize:14.0f];
    self.lblLoadingText.textAlignment = NSTextAlignmentCenter;
    self.lblLoadingText.text = @"Загрузка потока...";
    [self.loadingContainer addSubview:self.lblLoadingText];
    
    [self showLoadingIndicator];
    
    self.scrubbingIndicatorView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 160, 60)];
    self.scrubbingIndicatorView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.75f];
    self.scrubbingIndicatorView.layer.cornerRadius = 12.0f;
    self.scrubbingIndicatorView.alpha = 0.0f;
    [self.overlayContainer addSubview:self.scrubbingIndicatorView];
    
    self.scrubbingDirectionIcon = [[UIImageView alloc] initWithFrame:CGRectMake(15, 15, 30, 30)];
    self.scrubbingDirectionIcon.contentMode = UIViewContentModeCenter;
    self.scrubbingDirectionIcon.backgroundColor = [UIColor clearColor];
    [self.scrubbingIndicatorView addSubview:self.scrubbingDirectionIcon];
    
    self.lblScrubbingTime = [[UILabel alloc] initWithFrame:CGRectMake(50, 0, 95, 60)];
    self.lblScrubbingTime.backgroundColor = [UIColor clearColor];
    self.lblScrubbingTime.textColor = [UIColor whiteColor];
    self.lblScrubbingTime.font = [UIFont boldSystemFontOfSize:22.0f];
    self.lblScrubbingTime.textAlignment = NSTextAlignmentLeft;
    [self.scrubbingIndicatorView addSubview:self.lblScrubbingTime];
    
    self.zoomLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 130, 50)];
    self.zoomLabel.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.75f];
    self.zoomLabel.layer.cornerRadius = 12.0f;
    self.zoomLabel.layer.masksToBounds = YES;
    self.zoomLabel.textColor = [UIColor whiteColor];
    self.zoomLabel.font = [UIFont boldSystemFontOfSize:18.0f];
    self.zoomLabel.textAlignment = NSTextAlignmentCenter;
    self.zoomLabel.alpha = 0.0f;
    [self.overlayContainer addSubview:self.zoomLabel];
    
    // Под кнопками и шкалами
    self.subtitleLabel = [[HROutlinedLabel alloc] init];
    self.subtitleLabel.backgroundColor = [UIColor clearColor];
    self.subtitleLabel.textAlignment = NSTextAlignmentCenter;
    self.subtitleLabel.numberOfLines = 0;
    [self.overlayContainer addSubview:self.subtitleLabel];
    
    [self buildTopBar];
    [self buildCards];
    [self buildSubtitlesButton];
    [self updateSubtitles];
    
    self.systemVolumeInterceptor = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 10, 10)];
    self.systemVolumeInterceptor.clipsToBounds = YES;
    self.systemVolumeInterceptor.alpha = 0.01f;
    [self.view addSubview:self.systemVolumeInterceptor];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPlayerStateChanged:)
                                                 name:MPMoviePlayerPlaybackStateDidChangeNotification
                                               object:self.moviePlayer];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPlayerLoadStateChanged:)
                                                 name:MPMoviePlayerLoadStateDidChangeNotification
                                               object:self.moviePlayer];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPlayerDidFinish:)
                                                 name:MPMoviePlayerPlaybackDidFinishNotification
                                               object:self.moviePlayer];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reportPosition)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    [self layoutAllElements];
}

#pragma mark - Вспомогательные методы таймеров и оверлея

- (void)ensureOverlayOnTop
{
    if (self.overlayContainer && self.overlayContainer.superview == self.view) {
        [self.view bringSubviewToFront:self.overlayContainer];
    }
}

- (void)startSyncTimer
{
    [self.playbackSyncTimer invalidate];
    self.playbackSyncTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                              target:self
                                                            selector:@selector(updatePlaybackProgress)
                                                            userInfo:nil
                                                             repeats:YES];
}

- (void)stopTimers
{
    [self.playbackSyncTimer invalidate];
    self.playbackSyncTimer = nil;
    [self.autoHideHUDTimer invalidate];
    self.autoHideHUDTimer = nil;
    [self.subtitleTimer invalidate];
    self.subtitleTimer = nil;
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    [HRBackgroundAudio sharedAudio].videoPlayerVisible = NO;
}

#pragma mark - Публичное API

- (void)playNewVideoWithURL:(NSURL *)url
                      title:(NSString *)title
            subtitlesSource:(NSString *)subtitlesSource
              startPosition:(NSTimeInterval)startPosition
            positionHandler:(HRPlaybackPositionHandler)positionHandler
{
    [self reportPosition];
    self.positionHandler = positionHandler;
    self.startPosition = startPosition;
    self.startAttempts = 0;
    self.knownPosition = 0.0;
    self.knownDuration = 0.0;
    self.lastReportedPosition = 0.0;
    self.waitsForNewVideo = YES;
    self.subtitlesSource = subtitlesSource;
    
    self.movieTitle = title;
    self.timelineSlider.value = 0.0f;
    self.lblCurrentTime.text = @"00:00";
    self.lblRemainingTime.text = @"-00:00";
    
    [self showLoadingIndicator];
    
    // Временно отключаем прослушивание финиша, чтобы команда stop не закрыла плеер
    [[NSNotificationCenter defaultCenter] removeObserver:self name:MPMoviePlayerPlaybackDidFinishNotification object:self.moviePlayer];
    
    [self.moviePlayer stop];
    [self.moviePlayer setContentURL:url];
    // Уведомления от остановки прежнего видео могли снять ожидание
    self.waitsForNewVideo = YES;
    [self.moviePlayer play];
    
    // Включаем прослушивание обратно для новой серии
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onPlayerDidFinish:) name:MPMoviePlayerPlaybackDidFinishNotification object:self.moviePlayer];
    
    [self ensureOverlayOnTop];
    [self showHUDAnimated];
}

- (void)showLoadingIndicator
{
    [self ensureOverlayOnTop];
    self.loadingContainer.alpha = 1.0f;
    [self.loadingSpinner startAnimating];
}

- (void)hideLoadingIndicator
{
    self.loadingContainer.alpha = 0.0f;
    [self.loadingSpinner stopAnimating];
}

#pragma mark - Масштаб видео

- (void)handlePinchGesture:(UIPinchGestureRecognizer *)pinch
{
    if (pinch.state == UIGestureRecognizerStateBegan) {
        [self.autoHideHUDTimer invalidate];
        if (self.moviePlayer.scalingMode == MPMovieScalingModeAspectFill) {
            // Видео уже увеличено кнопкой: продолжаем с того же размера
            self.moviePlayer.scalingMode = MPMovieScalingModeAspectFit;
            [self changeVideoZoomTo:[self zoomWithoutBars]];
        }
        self.pinchInitialZoom = self.videoZoom;
        [UIView animateWithDuration:0.15 animations:^{
            self.zoomLabel.alpha = 1.0f;
        }];
    }
    
    if (pinch.state == UIGestureRecognizerStateBegan || pinch.state == UIGestureRecognizerStateChanged) {
        CGFloat zoom = self.pinchInitialZoom * pinch.scale;
        CGFloat noBars = [self zoomWithoutBars];
        BOOL snaps = (noBars > 1.0f + kZoomSnapDistance && fabsf(zoom - noBars) < kZoomSnapDistance);
        [self changeVideoZoomTo:snaps ? noBars : zoom];
        self.zoomLabel.text = snaps ? @"Без полос" : [NSString stringWithFormat:@"%ld%%", (long)lroundf(self.videoZoom * 100.0f)];
    } else if (pinch.state == UIGestureRecognizerStateEnded || pinch.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.25 delay:0.4 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.zoomLabel.alpha = 0.0f;
        } completion:nil];
        if (self.isHUDVisible) [self scheduleControlsHiding];
    }
}

- (void)changeVideoZoomTo:(CGFloat)zoom
{
    self.videoZoom = MAX(1.0f, MIN(zoom, kMaxVideoZoom));
    [self layoutVideo];
}

// Во сколько раз увеличить картинку, чтобы чёрные полосы ушли за края экрана. 1, если размер видео ещё неизвестен
- (CGFloat)zoomWithoutBars
{
    CGSize video = self.moviePlayer.naturalSize;
    CGSize screen = self.view.bounds.size;
    if (video.width <= 0.0f || video.height <= 0.0f || screen.width <= 0.0f || screen.height <= 0.0f) return 1.0f;
    
    CGFloat scaleX = screen.width / video.width;
    CGFloat scaleY = screen.height / video.height;
    return MIN(MAX(scaleX, scaleY) / MIN(scaleX, scaleY), kMaxVideoZoom);
}

- (void)layoutVideo
{
    // У увеличенного элемента frame задавать нельзя, только bounds и center
    CGSize screen = self.view.bounds.size;
    self.videoZoomView.bounds = CGRectMake(0.0f, 0.0f, screen.width, screen.height);
    self.videoZoomView.center = CGPointMake(screen.width / 2.0f, screen.height / 2.0f);
    self.videoZoomView.transform = CGAffineTransformMakeScale(self.videoZoom, self.videoZoom);
}

#pragma mark - Субтитры

- (void)setSubtitlesSource:(NSString *)source
{
    _subtitlesSource = [source copy];
    self.subtitlesURL = [HRSubtitles russianURLFromSource:source];
    self.subtitles = nil;
    self.subtitlesLoading = NO;
    self.subtitlesFailed = NO;
    self.subtitlesGeneration++;
    NSLog(@"[HRSubtitles] Ответ сайта: %@", ([source length] > 400) ? [source substringToIndex:400] : source);
    
    if ([self isViewLoaded]) [self updateSubtitles];
}

- (void)buildSubtitlesButton
{
    self.btnSubtitles = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnSubtitles.layer.cornerRadius = 6.0f;
    self.btnSubtitles.layer.borderWidth = 1.0f;
    self.btnSubtitles.layer.borderColor = [UIColor colorWithWhite:0.25f alpha:0.7f].CGColor;
    self.btnSubtitles.titleLabel.font = [UIFont boldSystemFontOfSize:12.0f];
    [self.btnSubtitles setTitle:@"СУБ" forState:UIControlStateNormal];
    [self.btnSubtitles setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.btnSubtitles addTarget:self action:@selector(onSubtitlesTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.overlayContainer addSubview:self.btnSubtitles];
}

- (void)onSubtitlesTapped
{
    // После неудачной загрузки нажатие пробует ещё раз
    self.subtitlesEnabled = !self.subtitlesEnabled || self.subtitlesFailed;
    self.subtitlesFailed = NO;
    [[NSUserDefaults standardUserDefaults] setBool:self.subtitlesEnabled forKey:kSubtitlesEnabledKey];
    [self updateSubtitles];
    [self scheduleControlsHiding];
}

// Приводит кнопку, текст, загрузку и таймер в соответствие с текущим видео и выбором пользователя
- (void)updateSubtitles
{
    BOOL isOn = self.subtitlesEnabled && !self.subtitlesFailed;
    self.btnSubtitles.hidden = (self.subtitlesURL == nil);
    self.btnSubtitles.backgroundColor = isOn ? [UIColor colorWithRed:0.86f green:0.08f blue:0.12f alpha:1.0f]
                                             : [UIColor colorWithWhite:0.12f alpha:0.8f];
    [self showSubtitleText:nil];
    [self.view setNeedsLayout];
    
    if (isOn && self.subtitlesURL && !self.subtitles && !self.subtitlesLoading) [self loadSubtitles];
    [self updateSubtitleTimer];
}

- (void)loadSubtitles
{
    self.subtitlesLoading = YES;
    NSUInteger generation = self.subtitlesGeneration;
    __weak HRGestureMoviePlayerViewController *weakSelf = self;
    [HRSubtitles loadFromURL:self.subtitlesURL completion:^(HRSubtitles *subtitles) {
        HRGestureMoviePlayerViewController *strongSelf = weakSelf;
        // Плеер закрыт или уже идёт другая серия
        if (!strongSelf || generation != strongSelf.subtitlesGeneration) return;
        
        strongSelf.subtitlesLoading = NO;
        strongSelf.subtitles = subtitles;
        strongSelf.subtitlesFailed = (subtitles == nil);
        [strongSelf updateSubtitles];
        if (!subtitles && strongSelf.subtitlesEnabled) {
            [strongSelf showSubtitleText:@"Не удалось загрузить субтитры"];
            [strongSelf performSelector:@selector(showSubtitleText:) withObject:nil afterDelay:3.0];
        }
    }];
}

- (void)updateSubtitleTimer
{
    // Таймер удерживает плеер, поэтому без playbackSyncTimer (экран закрыт) не запускаем и его
    BOOL needed = self.subtitlesEnabled && self.subtitles && self.playbackSyncTimer;
    if (!needed) {
        [self.subtitleTimer invalidate];
        self.subtitleTimer = nil;
    } else if (!self.subtitleTimer) {
        self.subtitleTimer = [NSTimer scheduledTimerWithTimeInterval:kSubtitleInterval
                                                              target:self
                                                            selector:@selector(updateSubtitleText)
                                                            userInfo:nil
                                                             repeats:YES];
    }
}

- (void)updateSubtitleText
{
    NSTimeInterval time = self.moviePlayer.currentPlaybackTime;
    BOOL known = !self.waitsForNewVideo && !isnan(time);
    [self showSubtitleText:known ? [self.subtitles textAtTime:time] : nil];
}

- (void)showSubtitleText:(NSString *)text
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showSubtitleText:) object:nil];
    if (text == self.subtitleLabel.text || [text isEqualToString:self.subtitleLabel.text]) return;
    self.subtitleLabel.text = text;
    [self layoutSubtitle];
}

// Над кнопками, а когда они скрыты, у нижнего края
- (void)layoutSubtitle
{
    if ([self.subtitleLabel.text length] == 0) {
        self.subtitleLabel.frame = CGRectZero;
        return;
    }
    
    CGFloat screenW = self.view.bounds.size.width;
    CGFloat screenH = self.view.bounds.size.height;
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    BOOL isPhonePortrait = !isPad && screenW < screenH;
    self.subtitleLabel.font = [UIFont boldSystemFontOfSize:isPad ? 28.0f : (isPhonePortrait ? 16.0f : 19.0f)];
    
    // На iPhone стоя текст идёт под шкалами, иначе между ними
    HRScaleMetrics metrics = HRCurrentScaleMetrics();
    CGFloat sideSpace = isPhonePortrait ? 10.0f : metrics.margin + metrics.width + 8.0f;
    CGFloat width = screenW - sideSpace * 2.0f;
    CGSize size = [self.subtitleLabel.text sizeWithFont:self.subtitleLabel.font
                                     constrainedToSize:CGSizeMake(width, screenH / 2.0f)
                                         lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat height = ceilf(size.height) + 6.0f; // запас на обводку
    CGFloat bottom = self.isHUDVisible ? self.cardPlayback.frame.origin.y - 6.0f : screenH - (isPad ? 30.0f : 10.0f);
    self.subtitleLabel.frame = CGRectMake(sideSpace, floorf(bottom - height), width, height);
}

#pragma mark - Место просмотра

- (void)reportPosition
{
    if (!self.positionHandler || self.knownDuration <= 0.0) return;
    self.lastReportedPosition = self.knownPosition;
    self.positionHandler(self.knownPosition, self.knownDuration);
}

- (void)trackPosition:(NSTimeInterval)time duration:(NSTimeInterval)dur
{
    if (self.waitsForNewVideo) return;
    if (self.startPosition > 0.0) {
        [self moveToStartPositionFromTime:time duration:dur];
        return;
    }
    
    self.knownPosition = time;
    self.knownDuration = dur;
    if (fabs(time - self.lastReportedPosition) >= kPositionReportInterval) {
        [self reportPosition];
    }
}

- (void)moveToStartPositionFromTime:(NSTimeInterval)time duration:(NSTimeInterval)dur
{
    MPMovieLoadState loadState = self.moviePlayer.loadState;
    if (self.moviePlayer.playbackState != MPMoviePlaybackStatePlaying ||
        !(loadState & (MPMovieLoadStatePlayable | MPMovieLoadStatePlaythroughOK))) return;
    
    if (self.startAttempts > 0 && time >= self.startPosition - kStartPositionTolerance) {
        NSLog(@"[HRGesturePlayer] Продолжение с %.0f с: сейчас %.0f с, попыток %ld", self.startPosition, time, (long)self.startAttempts);
        self.startPosition = 0.0;
        self.lastReportedPosition = time;
        return;
    }
    
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.startAttempts > 0 && now - self.lastStartAttemptTime < kStartPositionRetryInterval) return;
    
    if (self.startPosition >= dur || self.startAttempts >= kStartPositionMaxAttempts) {
        NSLog(@"[HRGesturePlayer] Не удалось продолжить с %.0f с: сейчас %.0f с из %.0f", self.startPosition, time, dur);
        self.startPosition = 0.0;
        return;
    }
    
    self.startAttempts++;
    self.lastStartAttemptTime = now;
    self.moviePlayer.currentPlaybackTime = self.startPosition;
    [self updateUIWithTime:self.startPosition duration:dur];
}

// Пользователь перемотал сам: переходить к сохранённому месту уже не нужно
- (void)seekByUserToTime:(NSTimeInterval)time
{
    self.startPosition = 0.0;
    self.moviePlayer.currentPlaybackTime = time;
}

#pragma mark - Жесты

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch
{
    if ([touch.view isKindOfClass:[UIControl class]]) return NO;
    if ([touch.view isDescendantOfView:self.cardPlayback]) return NO;
    if ([touch.view isDescendantOfView:self.topHUDBar]) return NO;
    return YES;
}

- (void)handleScreenTap:(UITapGestureRecognizer *)tap
{
    [self toggleHUDVisibility];
}

- (void)handlePanGesture:(UIPanGestureRecognizer *)pan
{
    CGPoint location = [pan locationInView:self.view];
    CGPoint velocity = [pan velocityInView:self.view];
    CGPoint translation = [pan translationInView:self.view];
    
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self.autoHideHUDTimer invalidate];
        
        if (fabs(velocity.x) > fabs(velocity.y)) {
            self.isPanHorizontal = YES;
            self.isScrubbing = YES;
            self.panInitialTime = self.moviePlayer.currentPlaybackTime;
            self.targetSeekTime = self.panInitialTime;
            
            [UIView animateWithDuration:0.2 animations:^{
                self.scrubbingIndicatorView.alpha = 1.0f;
            }];
            
        } else {
            self.isPanHorizontal = NO;
            self.isPanLeftHalf = (location.x < self.view.bounds.size.width / 2.0);
            
            self.panLevel = self.isPanLeftHalf ? [self currentBrightness] : [MPMusicPlayerController applicationMusicPlayer].volume;
            [self changePanLevelTo:self.panLevel];
            [pan setTranslation:CGPointZero inView:self.view];
            
            // При скрытых кнопках показываем только ту шкалу, которую меняют
            [UIView animateWithDuration:0.15 animations:^{
                (self.isPanLeftHalf ? self.brightnessScale : self.volumeScale).alpha = 1.0f;
            }];
        }
    }
    else if (pan.state == UIGestureRecognizerStateChanged) {
        if (self.isPanHorizontal) {
            NSTimeInterval deltaT = translation.x * 1.5;
            self.targetSeekTime = self.panInitialTime + deltaT;
            
            NSTimeInterval dur = self.moviePlayer.duration;
            if (self.targetSeekTime < 0) self.targetSeekTime = 0;
            if (!isnan(dur) && dur > 0.1 && self.targetSeekTime > dur) {
                self.targetSeekTime = dur;
            }
            
            [self updateUIWithTime:self.targetSeekTime duration:dur];
            
            if (translation.x > 0) {
                self.scrubbingDirectionIcon.image = [self drawScrubbingArrowsIsForward:YES];
            } else if (translation.x < 0) {
                self.scrubbingDirectionIcon.image = [self drawScrubbingArrowsIsForward:NO];
            }
            
            self.lblScrubbingTime.text = [NSString stringWithFormat:@"%02ld:%02ld", (long)(self.targetSeekTime / 60), (long)((NSInteger)self.targetSeekTime % 60)];
            
        } else {
            // Сдвиг считаем от прошлого события: дойдя до края шкалы, можно сразу вести палец обратно
            [pan setTranslation:CGPointZero inView:self.view];
            CGFloat level = self.panLevel - translation.y / MAX(self.levelSwipeLength, 1.0f);
            [self changePanLevelTo:MAX(0.0f, MIN(level, 1.0f))];
        }
    }
    else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (self.isPanHorizontal) {
            [self seekByUserToTime:self.targetSeekTime];
            self.isScrubbing = NO;
            
            [UIView animateWithDuration:0.25 animations:^{
                self.scrubbingIndicatorView.alpha = 0.0f;
            }];
        } else if (!self.isHUDVisible) {
            [UIView animateWithDuration:0.25 delay:0.6 options:UIViewAnimationOptionAllowUserInteraction animations:^{
                self.brightnessScale.alpha = 0.0f;
                self.volumeScale.alpha = 0.0f;
            } completion:nil];
        }
        
        if (self.isHUDVisible) {
            [self scheduleControlsHiding];
        }
    }
}

#pragma mark - Вёрстка (с учетом iPhone 4S 320x480)

- (void)layoutAllElements
{
    CGFloat screenW = self.view.bounds.size.width;
    CGFloat screenH = self.view.bounds.size.height;
    BOOL isLandscape = (screenW > screenH);
    BOOL isSmallScreen = (!isLandscape && screenH <= 480.0f); // Экран iPhone 4S
    
    self.scrubbingIndicatorView.center = CGPointMake(screenW / 2.0f, screenH / 2.0f - 40.0f);
    self.zoomLabel.center = self.scrubbingIndicatorView.center;
    [self layoutVideo];
    
    self.topHUDBar.frame = CGRectMake(0, 0, screenW, 50.0f);
    self.btnBack.frame = CGRectMake(6, 5, 80, 40);
    self.btnFullscreen.frame = CGRectMake(screenW - 42, 9, 32, 32);
    
    CGFloat leftEdge = 90.0f;
    CGFloat rightEdge = screenW - 46.0f;
    
    // На iPhone стоя в верхней панели тесно, поэтому кнопка субтитров стоит под ней
    BOOL hasSubtitles = !self.btnSubtitles.hidden;
    BOOL isPhonePortrait = !isLandscape && UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad;
    if (isPhonePortrait) {
        self.btnSubtitles.frame = CGRectMake(screenW - 50.0f, 55.0f, 42.0f, 32.0f);
    } else {
        self.btnSubtitles.frame = CGRectMake(screenW - 92.0f, 9.0f, 42.0f, 32.0f);
        if (hasSubtitles) rightEdge -= 50.0f;
    }
    CGFloat timeLblW = 44.0f;
    
    self.lblCurrentTime.frame = CGRectMake(leftEdge, 14, timeLblW, 22);
    self.lblRemainingTime.frame = CGRectMake(rightEdge - 56.0f, 14, 56.0f, 22);
    
    CGFloat sliderX = leftEdge + timeLblW + 6.0f;
    CGFloat sliderW = (rightEdge - 56.0f - 6.0f) - sliderX;
    self.timelineSlider.frame = CGRectMake(sliderX, 13, sliderW, 24);
    
    HRScaleMetrics metrics = HRCurrentScaleMetrics();
    CGFloat scaleSpace = metrics.margin + metrics.width + 8.0f; // место, которое шкала занимает у края
    
    // В горизонтальной ориентации панель стоит между шкалами, в вертикальной под ними
    CGFloat maxCardW = 440.0f;
    CGFloat basePadX = isLandscape ? scaleSpace : 12.0f;
    CGFloat cardW = screenW - (basePadX * 2.0f);
    
    if (cardW > maxCardW) {
        cardW = maxCardW;
    }
    CGFloat padX = (screenW - cardW) / 2.0f;
    
    // Компактные высоты для горизонтальной ориентации и для экрана 3.5" (4S)
    CGFloat card1H = (isLandscape || isSmallScreen) ? 68.0f : 88.0f;
    CGFloat bottomMargin = (isLandscape || isSmallScreen) ? 8.0f : 16.0f;
    CGFloat startY = screenH - card1H - bottomMargin;
    
    self.cardPlayback.frame = CGRectMake(padX, startY, cardW, card1H);
    
    // Полный ход чуть меньше половины экрана: весь диапазон проходится одним движением даже от середины.
    // Свайп такой же длины, как шкала, поэтому ползунок идёт вровень с пальцем
    CGFloat scaleTop = 50.0f + 8.0f;
    CGFloat scaleBottom = (padX >= scaleSpace) ? screenH - 8.0f : startY - 8.0f;
    if (hasSubtitles && isPhonePortrait) {
        scaleTop += 36.0f;    // кнопка субтитров
        scaleBottom -= 44.0f; // две строки текста
    }
    CGFloat fixedH = metrics.thumbSize + metrics.extraHeight;
    CGFloat scaleH = MIN(screenH * 0.45f, metrics.maxSwipe) + fixedH;
    scaleH = floorf(MIN(scaleH, scaleBottom - scaleTop));
    self.levelSwipeLength = scaleH - fixedH;
    
    CGFloat scaleY = floorf((screenH - scaleH) / 2.0f);
    scaleY = MAX(scaleTop, MIN(scaleY, scaleBottom - scaleH));
    self.brightnessScale.frame = CGRectMake(metrics.margin, scaleY, metrics.width, scaleH);
    self.volumeScale.frame = CGRectMake(screenW - metrics.margin - metrics.width, scaleY, metrics.width, scaleH);
    [self layoutScale:self.brightnessScale slider:self.brightnessSlider label:self.brightnessValueLabel];
    [self layoutScale:self.volumeScale slider:self.volumeSlider label:self.volumeValueLabel];
    
    CGFloat midX = cardW / 2.0f;
    CGFloat midY = card1H / 2.0f;
    CGFloat playW = (isLandscape || isSmallScreen) ? 62.0f : 72.0f;
    CGFloat playH = (isLandscape || isSmallScreen) ? 46.0f : 52.0f;
    self.btnPlayPause.frame = CGRectMake(midX - (playW / 2.0f), midY - (playH / 2.0f), playW, playH);
    
    CGFloat colW = cardW / 5.0f;
    self.btnStepBack30.center = CGPointMake(colW * 0.55f, midY);
    self.btnPreviousTrack.center = CGPointMake(colW * 1.55f, midY);
    self.btnNextTrack.center = CGPointMake(colW * 3.45f, midY);
    self.btnStepForward30.center = CGPointMake(colW * 4.45f, midY);
    
    [self layoutSubtitle];
}

#pragma mark - Векторная Графика

- (UIImage *)drawScrubbingArrowsIsForward:(BOOL)isForward
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    
    UIBezierPath *path = [UIBezierPath bezierPath];
    if (isForward) {
        [path moveToPoint:CGPointMake(2, 6)];
        [path addLineToPoint:CGPointMake(12, 15)];
        [path addLineToPoint:CGPointMake(2, 24)];
        [path closePath];
        
        [path moveToPoint:CGPointMake(16, 6)];
        [path addLineToPoint:CGPointMake(26, 15)];
        [path addLineToPoint:CGPointMake(16, 24)];
        [path closePath];
    } else {
        [path moveToPoint:CGPointMake(14, 6)];
        [path addLineToPoint:CGPointMake(4, 15)];
        [path addLineToPoint:CGPointMake(14, 24)];
        [path closePath];
        
        [path moveToPoint:CGPointMake(28, 6)];
        [path addLineToPoint:CGPointMake(18, 15)];
        [path addLineToPoint:CGPointMake(28, 24)];
        [path closePath];
    }
    [path fill];
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawPlayIcon
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(12, 6)];
    [path addLineToPoint:CGPointMake(34, 20)];
    [path addLineToPoint:CGPointMake(12, 34)];
    [path closePath];
    [path fill];
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawPauseIcon
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    
    UIBezierPath *bar1 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(10, 8, 7, 24) cornerRadius:1.5];
    [bar1 fill];
    
    UIBezierPath *bar2 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(23, 8, 7, 24) cornerRadius:1.5];
    [bar2 fill];
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawBackArrowIcon
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 20), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(ctx, 2.5);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    
    CGContextMoveToPoint(ctx, 10, 2);
    CGContextAddLineToPoint(ctx, 2, 10);
    CGContextAddLineToPoint(ctx, 10, 18);
    CGContextStrokePath(ctx);
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawFullscreenIcon
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(20, 20), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(ctx, 2.0);
    CGContextSetLineCap(ctx, kCGLineCapSquare);
    
    CGContextMoveToPoint(ctx, 11, 2);
    CGContextAddLineToPoint(ctx, 18, 2);
    CGContextAddLineToPoint(ctx, 18, 9);
    CGContextMoveToPoint(ctx, 18, 2);
    CGContextAddLineToPoint(ctx, 11, 9);
    
    CGContextMoveToPoint(ctx, 9, 18);
    CGContextAddLineToPoint(ctx, 2, 18);
    CGContextAddLineToPoint(ctx, 2, 11);
    CGContextMoveToPoint(ctx, 2, 18);
    CGContextAddLineToPoint(ctx, 9, 11);
    
    CGContextStrokePath(ctx);
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawTrackSkipIconIsForward:(BOOL)isForward
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    
    if (isForward) {
        CGContextMoveToPoint(ctx, 4, 6);
        CGContextAddLineToPoint(ctx, 18, 14);
        CGContextAddLineToPoint(ctx, 4, 22);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
        CGContextFillRect(ctx, CGRectMake(20, 6, 4, 16));
    } else {
        CGContextFillRect(ctx, CGRectMake(4, 6, 4, 16));
        CGContextMoveToPoint(ctx, 24, 6);
        CGContextAddLineToPoint(ctx, 10, 14);
        CGContextAddLineToPoint(ctx, 24, 22);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    }
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawCircularStep30IconIsForward:(BOOL)isForward
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(ctx, 2.0);
    
    CGFloat startAngle = isForward ? -M_PI_2 + 0.5 : -M_PI_2 - 0.5;
    CGFloat endAngle = isForward ? (3 * M_PI_2 - 0.5) : (-5 * M_PI_2 + 0.5);
    int clockwise = isForward ? 0 : 1;
    CGContextAddArc(ctx, 22, 22, 14, startAngle, endAngle, clockwise);
    CGContextStrokePath(ctx);
    
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    if (isForward) {
        [arrow moveToPoint:CGPointMake(24, 5)];
        [arrow addLineToPoint:CGPointMake(29, 9)];
        [arrow addLineToPoint:CGPointMake(24, 13)];
    } else {
        [arrow moveToPoint:CGPointMake(20, 5)];
        [arrow addLineToPoint:CGPointMake(15, 9)];
        [arrow addLineToPoint:CGPointMake(20, 13)];
    }
    [arrow closePath];
    [arrow fill];
    
    NSString *numStr = @"30";
    UIFont *font = [UIFont boldSystemFontOfSize:11.0];
    CGSize strSize = [numStr sizeWithFont:font];
    CGRect strRect = CGRectMake((44 - strSize.width) / 2.0, (44 - strSize.height) / 2.0 + 0.5, strSize.width, strSize.height);
    [[UIColor whiteColor] set];
    [numStr drawInRect:strRect withFont:font];
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// Значки шкал описаны в сетке 24x24 и рисуются сразу в нужном размере, чтобы не размываться
- (CGContextRef)beginScaleIconWithSize:(CGFloat)size
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(ctx, size / 24.0f, size / 24.0f);
    return ctx;
}

- (UIImage *)drawSunIconWithSize:(CGFloat)size
{
    CGContextRef ctx = [self beginScaleIconWithSize:size];
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(ctx, 1.8);
    
    CGContextStrokeEllipseInRect(ctx, CGRectMake(7, 7, 10, 10));
    
    for (int i = 0; i < 8; i++) {
        CGFloat angle = i * M_PI / 4.0;
        CGFloat x1 = 12 + 6.5 * cos(angle);
        CGFloat y1 = 12 + 6.5 * sin(angle);
        CGFloat x2 = 12 + 9.5 * cos(angle);
        CGFloat y2 = 12 + 9.5 * sin(angle);
        CGContextMoveToPoint(ctx, x1, y1);
        CGContextAddLineToPoint(ctx, x2, y2);
    }
    CGContextStrokePath(ctx);
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)drawSpeakerIconWithSize:(CGFloat)size
{
    CGContextRef ctx = [self beginScaleIconWithSize:size];
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(ctx, 1.8);
    
    UIBezierPath *speaker = [UIBezierPath bezierPath];
    [speaker moveToPoint:CGPointMake(4, 9)];
    [speaker addLineToPoint:CGPointMake(8, 9)];
    [speaker addLineToPoint:CGPointMake(13, 5)];
    [speaker addLineToPoint:CGPointMake(13, 19)];
    [speaker addLineToPoint:CGPointMake(8, 15)];
    [speaker addLineToPoint:CGPointMake(4, 15)];
    [speaker closePath];
    [speaker fill];
    
    CGContextAddArc(ctx, 13, 12, 5, -M_PI / 3.0, M_PI / 3.0, 0);
    CGContextStrokePath(ctx);
    CGContextAddArc(ctx, 13, 12, 8, -M_PI / 3.0, M_PI / 3.0, 0);
    CGContextStrokePath(ctx);
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)customTrackImageWithColor:(UIColor *)color height:(CGFloat)height
{
    CGFloat cap = height / 2.0f + 1.0f;
    CGRect rect = CGRectMake(0, 0, cap * 2.0f + 4.0f, height);
    UIGraphicsBeginImageContextWithOptions(rect.size, NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:height / 2.0f];
    [path fill];
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() resizableImageWithCapInsets:UIEdgeInsetsMake(0, cap, 0, cap)];
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)customThumbImageWithSize:(CGFloat)size
{
    CGRect rect = CGRectMake(0, 0, size, size);
    UIGraphicsBeginImageContextWithOptions(rect.size, NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, 1), 2.0, [UIColor colorWithWhite:0 alpha:0.5].CGColor);
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextFillEllipseInRect(ctx, CGRectInset(rect, 1, 1));
    
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.65 alpha:1.0].CGColor);
    CGContextSetLineWidth(ctx, 0.5); // <-- Добавлен ctx
    CGContextStrokeEllipseInRect(ctx, CGRectInset(rect, 1, 1));
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
#pragma mark - Сборка HUD

- (void)buildTopBar
{
    self.topHUDBar = [[UIView alloc] initWithFrame:CGRectZero];
    self.topHUDBar.backgroundColor = [UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.92];
    [self.overlayContainer addSubview:self.topHUDBar];
    
    self.btnBack = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.btnBack setImage:[self drawBackArrowIcon] forState:UIControlStateNormal];
    [self.btnBack setTitle:@" Назад" forState:UIControlStateNormal];
    [self.btnBack setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnBack.titleLabel.font = [UIFont systemFontOfSize:16.0];
    [self.btnBack addTarget:self action:@selector(onCloseButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topHUDBar addSubview:self.btnBack];
    
    self.btnFullscreen = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnFullscreen.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.8];
    self.btnFullscreen.layer.cornerRadius = 6.0;
    self.btnFullscreen.layer.borderWidth = 1.0;
    self.btnFullscreen.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:0.7].CGColor;
    [self.btnFullscreen setImage:[self drawFullscreenIcon] forState:UIControlStateNormal];
    [self.btnFullscreen addTarget:self action:@selector(onToggleFullscreenTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topHUDBar addSubview:self.btnFullscreen];
    
    self.lblCurrentTime = [[UILabel alloc] init];
    self.lblCurrentTime.backgroundColor = [UIColor clearColor];
    self.lblCurrentTime.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    self.lblCurrentTime.font = [UIFont systemFontOfSize:13.0];
    self.lblCurrentTime.textAlignment = NSTextAlignmentRight;
    self.lblCurrentTime.text = @"00:00";
    [self.topHUDBar addSubview:self.lblCurrentTime];
    
    self.lblRemainingTime = [[UILabel alloc] init];
    self.lblRemainingTime.backgroundColor = [UIColor clearColor];
    self.lblRemainingTime.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    self.lblRemainingTime.font = [UIFont systemFontOfSize:13.0];
    self.lblRemainingTime.textAlignment = NSTextAlignmentLeft;
    self.lblRemainingTime.text = @"-00:00";
    [self.topHUDBar addSubview:self.lblRemainingTime];
    
    self.timelineSlider = [[UISlider alloc] init];
    [self.timelineSlider setMinimumTrackImage:[self customTrackImageWithColor:[UIColor colorWithRed:0.90 green:0.10 blue:0.14 alpha:1.0] height:4.0f] forState:UIControlStateNormal];
    [self.timelineSlider setMaximumTrackImage:[self customTrackImageWithColor:[UIColor colorWithRed:0.16 green:0.18 blue:0.22 alpha:1.0] height:4.0f] forState:UIControlStateNormal];
    [self.timelineSlider setThumbImage:[self customThumbImageWithSize:16.0f] forState:UIControlStateNormal];
    [self.timelineSlider addTarget:self action:@selector(onSliderTouchDown:) forControlEvents:UIControlEventTouchDown];
    [self.timelineSlider addTarget:self action:@selector(onSliderValueChanged:) forControlEvents:UIControlEventValueChanged];
    [self.timelineSlider addTarget:self action:@selector(onSliderTouchUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.topHUDBar addSubview:self.timelineSlider];
}

- (void)buildCards
{
    UIColor *cardBg = [UIColor colorWithRed:0.06 green:0.07 blue:0.09 alpha:0.95];
    CGColorRef cardBorder = [UIColor colorWithRed:0.14 green:0.16 blue:0.20 alpha:0.8].CGColor;
    
    self.cardPlayback = [[UIView alloc] init];
    self.cardPlayback.backgroundColor = cardBg;
    self.cardPlayback.layer.cornerRadius = 10.0f;
    self.cardPlayback.layer.borderWidth = 1.0f;
    self.cardPlayback.layer.borderColor = cardBorder;
    [self.overlayContainer addSubview:self.cardPlayback];
    
    self.btnPlayPause = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnPlayPause.backgroundColor = [UIColor colorWithRed:0.86 green:0.08 blue:0.12 alpha:1.0];
    self.btnPlayPause.layer.cornerRadius = 12.0f;
    [self.btnPlayPause setImage:self.cachedPlayImage forState:UIControlStateNormal];
    [self.btnPlayPause addTarget:self action:@selector(onPlayPauseTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardPlayback addSubview:self.btnPlayPause];
    
    self.btnPreviousTrack = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnPreviousTrack.frame = CGRectMake(0, 0, 44, 44);
    [self.btnPreviousTrack setImage:[self drawTrackSkipIconIsForward:NO] forState:UIControlStateNormal];
    [self.btnPreviousTrack addTarget:self action:@selector(onPrevTrackTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardPlayback addSubview:self.btnPreviousTrack];
    
    self.btnNextTrack = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnNextTrack.frame = CGRectMake(0, 0, 44, 44);
    [self.btnNextTrack setImage:[self drawTrackSkipIconIsForward:YES] forState:UIControlStateNormal];
    [self.btnNextTrack addTarget:self action:@selector(onNextTrackTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardPlayback addSubview:self.btnNextTrack];
    
    self.btnStepBack30 = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnStepBack30.frame = CGRectMake(0, 0, 46, 46);
    [self.btnStepBack30 setImage:[self drawCircularStep30IconIsForward:NO] forState:UIControlStateNormal];
    [self.btnStepBack30 addTarget:self action:@selector(onStepBack30Tapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardPlayback addSubview:self.btnStepBack30];
    
    self.btnStepForward30 = [UIButton buttonWithType:UIButtonTypeCustom];
    self.btnStepForward30.frame = CGRectMake(0, 0, 46, 46);
    [self.btnStepForward30 setImage:[self drawCircularStep30IconIsForward:YES] forState:UIControlStateNormal];
    [self.btnStepForward30 addTarget:self action:@selector(onStepForward30Tapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardPlayback addSubview:self.btnStepForward30];
    
    self.brightnessSlider = [self createLevelSlider];
    self.brightnessValueLabel = [self createLevelLabel];
    self.brightnessScale = [self createScaleWithIcon:[self drawSunIconWithSize:HRCurrentScaleMetrics().iconSize] slider:self.brightnessSlider label:self.brightnessValueLabel];
    
    self.volumeSlider = [self createLevelSlider];
    self.volumeValueLabel = [self createLevelLabel];
    self.volumeScale = [self createScaleWithIcon:[self drawSpeakerIconWithSize:HRCurrentScaleMetrics().iconSize] slider:self.volumeSlider label:self.volumeValueLabel];
    
    [self syncScalesWithSystem];
}

#pragma mark - Шкалы яркости и громкости

- (UISlider *)createLevelSlider
{
    HRScaleMetrics metrics = HRCurrentScaleMetrics();
    UISlider *slider = [[UISlider alloc] init];
    [slider setMinimumTrackImage:[self customTrackImageWithColor:[UIColor colorWithRed:0.90 green:0.10 blue:0.14 alpha:1.0] height:metrics.trackHeight] forState:UIControlStateNormal];
    [slider setMaximumTrackImage:[self customTrackImageWithColor:[UIColor colorWithRed:0.16 green:0.18 blue:0.22 alpha:1.0] height:metrics.trackHeight] forState:UIControlStateNormal];
    [slider setThumbImage:[self customThumbImageWithSize:metrics.thumbSize] forState:UIControlStateNormal];
    slider.transform = CGAffineTransformMakeRotation(-M_PI_2); // минимум внизу
    return slider;
}

- (UILabel *)createLevelLabel
{
    UILabel *label = [[UILabel alloc] init];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont boldSystemFontOfSize:HRCurrentScaleMetrics().fontSize];
    label.textAlignment = NSTextAlignmentCenter;
    return label;
}

// Шкала только показывает уровень. Касания проходят сквозь неё к жестам, поэтому менять уровень
// можно свайпом и по самой шкале, и по всей половине экрана
- (UIView *)createScaleWithIcon:(UIImage *)icon slider:(UISlider *)slider label:(UILabel *)label
{
    UIView *scale = [[UIView alloc] init];
    scale.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.09 alpha:0.80];
    scale.layer.cornerRadius = 10.0f;
    scale.userInteractionEnabled = NO;
    [self.overlayContainer addSubview:scale];
    
    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.tag = kScaleIconTag;
    [scale addSubview:iconView];
    [scale addSubview:slider];
    [scale addSubview:label];
    return scale;
}

- (void)layoutScale:(UIView *)scale slider:(UISlider *)slider label:(UILabel *)label
{
    CGFloat height = scale.bounds.size.height;
    HRScaleMetrics metrics = HRCurrentScaleMetrics();
    CGFloat midX = metrics.width / 2.0f;
    
    label.frame = CGRectMake(0.0f, 6.0f, metrics.width, metrics.labelHeight);
    [scale viewWithTag:kScaleIconTag].frame = CGRectMake(midX - metrics.iconSize / 2.0f, height - metrics.iconSize - 8.0f, metrics.iconSize, metrics.iconSize);
    
    // У повёрнутого элемента frame задавать нельзя, только bounds и center
    CGFloat sliderLength = height - metrics.extraHeight;
    slider.bounds = CGRectMake(0.0f, 0.0f, sliderLength, metrics.thumbSize + 8.0f);
    slider.center = CGPointMake(midX, metrics.labelHeight + 10.0f + sliderLength / 2.0f);
}

- (void)syncScalesWithSystem
{
    [self showLevel:[self currentBrightness] slider:self.brightnessSlider label:self.brightnessValueLabel];
    [self showLevel:[MPMusicPlayerController applicationMusicPlayer].volume slider:self.volumeSlider label:self.volumeValueLabel];
}

- (CGFloat)currentBrightness
{
    return [[UIScreen mainScreen] respondsToSelector:@selector(brightness)] ? [UIScreen mainScreen].brightness : 1.0f;
}

- (void)showLevel:(CGFloat)level slider:(UISlider *)slider label:(UILabel *)label
{
    slider.value = level;
    label.text = [NSString stringWithFormat:@"%ld", (long)lroundf(level * 100.0f)];
}

- (void)changePanLevelTo:(CGFloat)level
{
    self.panLevel = level;
    if (self.isPanLeftHalf) {
        if ([[UIScreen mainScreen] respondsToSelector:@selector(setBrightness:)]) {
            [UIScreen mainScreen].brightness = level;
        }
        [self showLevel:level slider:self.brightnessSlider label:self.brightnessValueLabel];
    } else {
        [MPMusicPlayerController applicationMusicPlayer].volume = level;
        [self showLevel:level slider:self.volumeSlider label:self.volumeValueLabel];
    }
}

#pragma mark - Закрытие

- (void)onCloseButtonTapped
{
    [self stopTimers];
    // До остановки: после неё плеер сообщает время 0
    [self reportPosition];
    [self.moviePlayer stop];
    [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Управление воспроизведением

- (void)onPlayPauseTapped
{
    if (self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying) {
        [self.moviePlayer pause];
        [self.btnPlayPause setImage:self.cachedPlayImage forState:UIControlStateNormal];
        self.lastRenderedPlaybackState = MPMoviePlaybackStatePaused;
        [self.autoHideHUDTimer invalidate];
    } else {
        [self.moviePlayer play];
        [self.btnPlayPause setImage:self.cachedPauseImage forState:UIControlStateNormal];
        self.lastRenderedPlaybackState = MPMoviePlaybackStatePlaying;
        [self scheduleControlsHiding];
    }
}

- (void)onStepBack30Tapped
{
    NSTimeInterval t = self.moviePlayer.currentPlaybackTime - 30.0;
    if (t < 0) t = 0;
    [self seekByUserToTime:t];
    [self updatePlaybackProgress];
    [self scheduleControlsHiding];
}

- (void)onStepForward30Tapped
{
    NSTimeInterval dur = self.moviePlayer.duration;
    NSTimeInterval t = self.moviePlayer.currentPlaybackTime + 30.0;
    if (!isnan(dur) && dur > 0.1 && t > dur) {
        t = dur - 1.0;
    }
    [self seekByUserToTime:t];
    [self updatePlaybackProgress];
    [self scheduleControlsHiding];
}

- (void)onPrevTrackTapped
{
    if (self.delegate && [self.delegate respondsToSelector:@selector(moviePlayerDidRequestPreviousTrack:)]) {
        [self.delegate moviePlayerDidRequestPreviousTrack:self];
    } else {
        [self seekByUserToTime:0.0];
        [self updatePlaybackProgress];
        [self scheduleControlsHiding];
    }
}

- (void)onNextTrackTapped
{
    if (self.delegate && [self.delegate respondsToSelector:@selector(moviePlayerDidRequestNextTrack:)]) {
        [self.delegate moviePlayerDidRequestNextTrack:self];
    } else {
        NSTimeInterval dur = self.moviePlayer.duration;
        if (!isnan(dur) && dur > 10.0) {
            [self seekByUserToTime:dur - 5.0];
        }
        [self updatePlaybackProgress];
        [self scheduleControlsHiding];
    }
}

- (void)onToggleFullscreenTapped
{
    if (self.videoZoom > 1.0f) {
        // Из увеличенного вида кнопка возвращает картинку целиком
        [UIView animateWithDuration:0.25 animations:^{
            [self changeVideoZoomTo:1.0f];
        }];
    } else if (self.moviePlayer.scalingMode == MPMovieScalingModeAspectFit) {
        self.moviePlayer.scalingMode = MPMovieScalingModeAspectFill;
    } else {
        self.moviePlayer.scalingMode = MPMovieScalingModeAspectFit;
    }
    [self scheduleControlsHiding];
}

#pragma mark - Таймлайн

- (void)onSliderTouchDown:(UISlider *)slider
{
    self.isScrubbing = YES;
    [self.autoHideHUDTimer invalidate];
}

- (void)onSliderValueChanged:(UISlider *)slider
{
    NSTimeInterval dur = self.moviePlayer.duration;
    if (!isnan(dur) && dur > 0.1) {
        NSTimeInterval cur = slider.value * dur;
        [self updateUIWithTime:cur duration:dur];
    }
}

- (void)onSliderTouchUp:(UISlider *)slider
{
    NSTimeInterval dur = self.moviePlayer.duration;
    if (!isnan(dur) && dur > 0.1) {
        [self seekByUserToTime:slider.value * dur];
    }
    self.isScrubbing = NO;
    [self scheduleControlsHiding];
}

- (void)updateUIWithTime:(NSTimeInterval)time duration:(NSTimeInterval)dur
{
    if (!isnan(dur) && dur > 0.1) {
        self.timelineSlider.value = (float)(time / dur);
        NSTimeInterval rem = dur - time;
        if (rem < 0) rem = 0;
        
        self.lblCurrentTime.text = [NSString stringWithFormat:@"%02ld:%02ld", (long)(time / 60), (long)((NSInteger)time % 60)];
        self.lblRemainingTime.text = [NSString stringWithFormat:@"-%02ld:%02ld", (long)(rem / 60), (long)((NSInteger)rem % 60)];
    }
}

- (void)updatePlaybackProgress
{
    if (self.isScrubbing) return;
    
    NSTimeInterval dur = self.moviePlayer.duration;
    NSTimeInterval cur = self.moviePlayer.currentPlaybackTime;
    
    if (!isnan(dur) && !isnan(cur) && dur > 0.1) {
        [self updateUIWithTime:cur duration:dur];
        [self trackPosition:cur duration:dur];
    }
    
    MPMoviePlaybackState currentState = self.moviePlayer.playbackState;
    if (currentState != self.lastRenderedPlaybackState) {
        self.lastRenderedPlaybackState = currentState;
        if (currentState == MPMoviePlaybackStatePlaying) {
            [self.btnPlayPause setImage:self.cachedPauseImage forState:UIControlStateNormal];
            // Убрана ошибочная остановка анимации загрузки здесь!
            // Скрытием индикатора теперь безопасно управляет onPlayerLoadStateChanged.
        } else {
            [self.btnPlayPause setImage:self.cachedPlayImage forState:UIControlStateNormal];
        }
    }
}

- (void)onPlayerStateChanged:(NSNotification *)note
{
    [self ensureOverlayOnTop];
    [self updatePlaybackProgress];
}

- (void)onPlayerLoadStateChanged:(NSNotification *)note
{
    [self ensureOverlayOnTop];
    MPMovieLoadState state = self.moviePlayer.loadState;
    if (state & (MPMovieLoadStatePlayable | MPMovieLoadStatePlaythroughOK)) {
        self.waitsForNewVideo = NO;
        [self hideLoadingIndicator];
    } else if (state & MPMovieLoadStateStalled) {
        [self showLoadingIndicator];
    }
}

- (void)onPlayerDidFinish:(NSNotification *)note
{
    [self hideLoadingIndicator];
    
    NSDictionary *userInfo = [note userInfo];
    NSNumber *reason = [userInfo objectForKey:MPMoviePlayerPlaybackDidFinishReasonUserInfoKey];
    NSInteger finishReason = reason ? [reason integerValue] : -1;
    
    if (finishReason == MPMovieFinishReasonPlaybackError) {
        NSError *error = [userInfo objectForKey:@"error"];
        NSLog(@"[HRGesturePlayer] Ошибка воспроизведения: %@", error);
        
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Ошибка воспроизведения"
                                                        message:@"Не удалось воспроизвести видеофайл. Возможно, файл повреждён или не поддерживается."
                                                       delegate:nil
                                              cancelButtonTitle:@"OK"
                                              otherButtonTitles:nil];
        [alert show];
        return;
    }
    
    // Естественное окончание видео (досмотрели до конца)
    if (finishReason == MPMovieFinishReasonPlaybackEnded) {
        [self reportPosition];
        BOOL autoPlayEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"HR_AUTOPLAY_NEXT_EPISODE"];
        
        BOOL nextStarted = NO;
        
        if (autoPlayEnabled && self.delegate && [self.delegate respondsToSelector:@selector(moviePlayerDidRequestNextTrack:)]) {
            // Запрашиваем следующую серию через делегат
            nextStarted = [self.delegate moviePlayerDidRequestNextTrack:self];
        }
        if (!nextStarted) {
            // Если автовоспроизведение выключено или следующей серии нет — закрываем плеер
            [self onCloseButtonTapped];
        }
    }
}

#pragma mark - Видимость HUD

- (void)toggleHUDVisibility
{
    if (self.isHUDVisible) {
        [self hideHUDAnimated];
    } else {
        [self showHUDAnimated];
    }
}

- (void)showHUDAnimated
{
    self.isHUDVisible = YES;
    [self.autoHideHUDTimer invalidate];
    
    [self ensureOverlayOnTop];
    // Громкость могли изменить кнопками на корпусе
    [self syncScalesWithSystem];
    
    [UIView animateWithDuration:0.25 animations:^{
        self.topHUDBar.alpha = 1.0f;
        self.btnSubtitles.alpha = 1.0f;
        [self layoutSubtitle];
        self.cardPlayback.alpha = 1.0f;
        self.brightnessScale.alpha = 1.0f;
        self.volumeScale.alpha = 1.0f;
    }];
    
    if (self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying) {
        [self scheduleControlsHiding];
    }
}

- (void)hideHUDAnimated
{
    if (self.isScrubbing) return;
    self.isHUDVisible = NO;
    [self.autoHideHUDTimer invalidate];
    
    [UIView animateWithDuration:0.25 animations:^{
        self.topHUDBar.alpha = 0.0f;
        self.btnSubtitles.alpha = 0.0f;
        [self layoutSubtitle];
        self.cardPlayback.alpha = 0.0f;
        self.brightnessScale.alpha = 0.0f;
        self.volumeScale.alpha = 0.0f;
    }];
}

- (void)scheduleControlsHiding
{
    [self.autoHideHUDTimer invalidate];
    self.autoHideHUDTimer = [NSTimer scheduledTimerWithTimeInterval:4.0
                                                             target:self
                                                           selector:@selector(hideHUDAnimated)
                                                           userInfo:nil
                                                            repeats:NO];
}

@end