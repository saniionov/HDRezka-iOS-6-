#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>

@class HRGestureMoviePlayerViewController;

@protocol HRGestureMoviePlayerDelegate <NSObject>
@optional
// Возвращают YES, если серия найдена и начала загружаться, и NO, если переключаться не на что
- (BOOL)moviePlayerDidRequestNextTrack:(HRGestureMoviePlayerViewController *)player;
- (BOOL)moviePlayerDidRequestPreviousTrack:(HRGestureMoviePlayerViewController *)player;
@end

// Сообщает, на каком месте сейчас видео (в секундах), чтобы его можно было запомнить
typedef void (^HRPlaybackPositionHandler)(NSTimeInterval position, NSTimeInterval duration);

@interface HRGestureMoviePlayerViewController : UIViewController

@property (nonatomic, strong, readonly) MPMoviePlayerController *moviePlayer;
@property (nonatomic, copy) NSString *movieTitle;
@property (nonatomic, weak) id<HRGestureMoviePlayerDelegate> delegate;

// С какой секунды начать, 0 — с начала. Задавать до показа плеера
@property (nonatomic, assign) NSTimeInterval startPosition;
// Вызывается примерно раз в 30 секунд, при закрытии плеера, сворачивании приложения и смене видео
@property (nonatomic, copy) HRPlaybackPositionHandler positionHandler;

// Субтитры из ответа сайта, строка "[Русский]https://…,[English]https://…". Кнопка есть, только если есть русские
@property (nonatomic, copy) NSString *subtitlesSource;

// Инициализация
- (instancetype)initWithContentURL:(NSURL *)url;

// Загрузка нового видео без пересоздания контроллера (для переключения серий)
// Место прежнего видео сообщается его обработчику до переключения
- (void)playNewVideoWithURL:(NSURL *)url
                      title:(NSString *)title
            subtitlesSource:(NSString *)subtitlesSource
              startPosition:(NSTimeInterval)startPosition
            positionHandler:(HRPlaybackPositionHandler)positionHandler;

// Управление спиннером снаружи (на время запроса API для следующей серии)
- (void)showLoadingIndicator;
- (void)hideLoadingIndicator;

@end