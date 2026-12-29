#import <Foundation/Foundation.h>
#import <sqlite3.h>

@class HRMovie;

// Место, на котором остановили видео
@interface HRPlaybackPosition : NSObject

@property (nonatomic, assign, readonly) NSTimeInterval position; // секунды от начала
@property (nonatomic, assign, readonly) NSTimeInterval duration; // длина видео

// «23:15», в том же виде, что и в плеере
- (NSString *)positionText;
- (NSString *)durationText;

@end

@interface HRDatabase : NSObject

+ (instancetype)sharedDatabase;

// Избранное с сохранением позиции (сезон, серия, озвучка)
- (BOOL)addFavorite:(HRMovie *)movie
             season:(NSString *)season
            episode:(NSString *)episode
       translatorId:(NSString *)translatorId;

- (BOOL)removeFavoriteWithMovieId:(NSString *)movieId;
- (BOOL)isFavorite:(NSString *)movieId;
- (NSArray *)allFavorites;

// История просмотров
- (void)savePlaybackHistoryForMovie:(HRMovie *)movie
                             season:(NSString *)season
                            episode:(NSString *)episode
                       translatorId:(NSString *)translatorId;

- (NSArray *)allHistory;
- (BOOL)clearHistory; // вместе с местами просмотра

// Место просмотра: своё у каждой серии, для фильма сезон и серия равны 0.
// Озвучка и качество не важны, скачанный файл использует то же место.
// Первая минута не запоминается, а почти досмотренное видео забывается и начнётся сначала
- (void)savePosition:(NSTimeInterval)position
            duration:(NSTimeInterval)duration
          forMovieId:(NSString *)movieId
              season:(NSInteger)season
             episode:(NSInteger)episode;

// nil, если продолжать не с чего
- (HRPlaybackPosition *)positionForMovieId:(NSString *)movieId
                                    season:(NSInteger)season
                                   episode:(NSInteger)episode;


// Отдельная база для тестов. В приложении только sharedDatabase
- (id)initWithPath:(NSString *)path;

- (void)setupDatabase;
- (BOOL)closeDatabase;

@end