#import <Foundation/Foundation.h>

@class HRMovie;
@class HRHTTPRequest;

// Домен и коды ошибок, которые возвращает HRStreamResolver
extern NSString * const HRStreamResolverErrorDomain;

typedef NS_ENUM(NSInteger, HRStreamResolverErrorCode) {
    HRStreamResolverErrorBadRequest = -1,      // нет данных для запроса
    HRStreamResolverErrorBadResponse = -2,     // ответ сервера не разобран
    HRStreamResolverErrorServerRefused = -3,   // success = false
    HRStreamResolverErrorNoStreams = -4,       // ответ успешный, но ссылок на видео нет
    HRStreamResolverErrorHTTPStatus = -5       // вместо страницы пришла ошибка (404, 503…)
};

// Блок для парсинга страницы фильма/сериала
// translators: словари с ключами id, name и premium (NSNumber BOOL)
typedef void (^HRMoviePageDetailsCompletionBlock)(NSString *descriptionText,
BOOL isSeries,
NSArray *translators,
NSArray *seasonsData,
NSInteger defaultTranslatorId,
NSError *error);

// Блок для получения конкретных потоков видео
typedef void (^HRStreamCompletionBlock)(NSDictionary *streams,
NSString *subtitles,
NSArray *updatedSeasonsData,
NSError *error);

// Запрос ссылок на весь сезон: серии запрашиваются по одной
@interface HRSeasonStreamsRequest : NSObject

// Только из главного потока. completion после отмены не вызывается, оставшиеся серии не запрашиваются
- (void)cancel;

@end

// Запросы возвращают объект для отмены (HRHTTPRequest), удерживать его не обязательно.
// Вызывать из главного потока
@interface HRStreamResolver : NSObject

// 1. Полная загрузка и разбор страницы фильма/сериала
+ (HRHTTPRequest *)fetchMoviePageDetails:(HRMovie *)movie
                   completion:(HRMoviePageDetailsCompletionBlock)completion;

// 2. Запрос потоков и сезонов (AJAX)
+ (HRHTTPRequest *)fetchStreamsForMovieId:(NSString *)movieId
                  translatorId:(NSInteger)translatorId
                        season:(NSInteger)season
                       episode:(NSInteger)episode
                      isSeries:(BOOL)isSeries
                        action:(NSString *)action
                    completion:(HRStreamCompletionBlock)completion;

// То же с выбором очереди. inBackground: для загрузок, чтобы не задерживать каталог и карточки
+ (HRHTTPRequest *)fetchStreamsForMovieId:(NSString *)movieId
                  translatorId:(NSInteger)translatorId
                        season:(NSInteger)season
                       episode:(NSInteger)episode
                      isSeries:(BOOL)isSeries
                        action:(NSString *)action
                  inBackground:(BOOL)inBackground
                    completion:(HRStreamCompletionBlock)completion;

// 3. Получение полного сезона (для скачивания / M3U)
+ (HRSeasonStreamsRequest *)fetchSeasonEpisodeStreamsForMovieId:(NSString *)movieId
                               translatorId:(NSInteger)translatorId
                                     season:(NSInteger)season
                               episodesList:(NSArray *)episodesList
                           preferredQuality:(NSString *)preferredQuality
                                 completion:(void (^)(NSArray *resolvedEpisodes))completion;

// Названия серий, на которые не пришли ссылки, или nil, если получены все
+ (NSString *)missingEpisodesTextForList:(NSArray *)episodesList
                        resolvedEpisodes:(NSArray *)resolvedEpisodes;

// 4. Вспомогательные парсеры URL
+ (NSDictionary *)parseStreamsFromRawURLString:(NSString *)rawString;
+ (NSString *)bestQualityKeyFromStreams:(NSDictionary *)streams preferredQuality:(NSString *)preferred;



// 5. метод резолвера для будущей праки ссылок
+ (void)resolveDirectMediaURL:(NSString *)rawURL
                   completion:(void (^)(NSString *resolvedURL))completion;


@end