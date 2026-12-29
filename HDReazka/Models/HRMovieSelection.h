#import <Foundation/Foundation.h>

// Выбор в карточке: озвучка, сезон, серия, качество и ссылки для них.
// Не обращается к сети и интерфейсу, поэтому целиком проверяется тестами.
//
// translators: словари с id, name и premium. seasonsData: словари с id, title и episodes (словари с id и name).
@interface HRMovieSelection : NSObject

@property (nonatomic, assign) BOOL isSeries;
@property (nonatomic, assign) NSInteger translatorId;
@property (nonatomic, assign) NSInteger season;
@property (nonatomic, assign) NSInteger episode;
@property (nonatomic, copy) NSString *quality;

@property (nonatomic, strong) NSDictionary *streams;   // качество → ссылка
@property (nonatomic, copy) NSString *subtitles;

@property (nonatomic, copy, readonly) NSArray *translators;
@property (nonatomic, copy, readonly) NSArray *seasonsData;

#pragma mark - Данные с сервера

// Новая страница: озвучка из истории сохраняется, если она есть на странице
- (void)applyPageWithSeries:(BOOL)isSeries
                translators:(NSArray *)translators
                seasonsData:(NSArray *)seasonsData
        defaultTranslatorId:(NSInteger)defaultTranslatorId;

// Новые сезоны озвучки. Если выбранных сезона или серии в них нет, выбираются первые
- (void)updateSeasonsData:(NSArray *)seasonsData;

// Ссылки получены: выбор рабочий, возвращаться к прежней озвучке больше не нужно
- (void)confirmWithStreams:(NSDictionary *)streams subtitles:(NSString *)subtitles;

- (void)clearStreams;

#pragma mark - Выбор пользователя

// Возвращают NO, если менять нечего
- (BOOL)selectTranslatorAtIndex:(NSInteger)index;
- (BOOL)selectSeasonAtIndex:(NSInteger)index;
- (BOOL)selectEpisodeAtIndex:(NSInteger)index;

#pragma mark - Недоступная озвучка

// Возвращает последнюю рабочую озвучку вместе с сезонами, серией и ссылками
- (BOOL)restorePreviousSelection;

// Один раз после загрузки страницы заменяет недоступную озвучку обычной
- (BOOL)fallBackToFreeTranslator;

#pragma mark - Чтение

- (NSString *)translatorName;
- (BOOL)isPremiumTranslator;
- (NSArray *)episodesForSelectedSeason;
- (NSArray *)availableQualities;
- (NSString *)bestStreamURL;

// Соседняя серия, при необходимости из соседнего сезона. offset: 1 или -1
- (BOOL)findEpisodeWithOffset:(NSInteger)offset
                   fromSeason:(NSInteger)season
                      episode:(NSInteger)episode
                 targetSeason:(NSInteger *)targetSeason
                targetEpisode:(NSInteger *)targetEpisode;

@end
