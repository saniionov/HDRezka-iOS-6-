#import <UIKit/UIKit.h>

@class HRMovie;
@class HRMovieSelection;
@class HRMovieExportActions;

@protocol HRMovieExportActionsDelegate <NSObject>

- (void)exportActions:(HRMovieExportActions *)actions setLoading:(BOOL)loading;

// Откуда открывать меню плейлиста. nil, если view карточки не загружено
- (UIView *)viewForPlaylistMenu:(HRMovieExportActions *)actions;
- (CGRect)anchorRectForPlaylistMenu:(HRMovieExportActions *)actions;

@end

// Загрузка и плейлисты из карточки: текущее видео и весь сезон.
// Сообщения показывает сам: сезон ставится в очередь, даже если карточку уже закрыли.
@interface HRMovieExportActions : NSObject

@property (nonatomic, weak) id<HRMovieExportActionsDelegate> delegate;

- (id)initWithMovie:(HRMovie *)movie selection:(HRMovieSelection *)selection;

- (void)downloadCurrentVideo;
- (void)downloadEntireSeason;
- (void)shareCurrentVideoM3U;
- (void)shareEntireSeasonM3U;

// Прекращает подготовку плейлиста сезона. На «Скачать сезон» не действует
- (void)cancelSeasonPlaylist;

@end
