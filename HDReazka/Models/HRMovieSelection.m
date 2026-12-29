#import "HRMovieSelection.h"
#import "HRStreamResolver.h"

@interface HRMovieSelection ()

@property (nonatomic, copy, readwrite) NSArray *translators;
@property (nonatomic, copy, readwrite) NSArray *seasonsData;
@property (nonatomic, assign) NSInteger defaultTranslatorId;

// Последний рабочий выбор: к нему возвращаемся, если новая озвучка не дала ссылок
@property (nonatomic, strong) NSDictionary *previousSelection;

// Разрешает один раз сменить недоступную озвучку из истории на обычную
@property (nonatomic, assign) BOOL canFallBackToFreeTranslator;

@end

@implementation HRMovieSelection

- (id)init
{
    self = [super init];
    if (self) {
        _translators = @[];
        _seasonsData = @[];
    }
    return self;
}

#pragma mark - Данные с сервера

- (void)applyPageWithSeries:(BOOL)isSeries
                translators:(NSArray *)translators
                seasonsData:(NSArray *)seasonsData
        defaultTranslatorId:(NSInteger)defaultTranslatorId
{
    self.isSeries = isSeries;
    self.defaultTranslatorId = defaultTranslatorId;
    self.canFallBackToFreeTranslator = YES;
    self.previousSelection = nil;
    self.translators = translators ?: @[];
    self.seasonsData = seasonsData ?: @[];
    
    BOOL selectedTranslatorExists = NO;
    BOOL defaultTranslatorExists = NO;
    NSInteger firstTranslatorId = 0;
    for (NSDictionary *translator in self.translators) {
        NSInteger translatorId = [[translator objectForKey:@"id"] integerValue];
        if (firstTranslatorId == 0) firstTranslatorId = translatorId;
        if (translatorId == self.translatorId) selectedTranslatorExists = YES;
        if (translatorId == defaultTranslatorId) defaultTranslatorExists = YES;
    }
    
    if ([self.translators count] > 0 && !selectedTranslatorExists) {
        if (defaultTranslatorId > 0 && defaultTranslatorExists) {
            self.translatorId = defaultTranslatorId;
        } else {
            self.translatorId = firstTranslatorId;
        }
    } else if (self.translatorId == 0) {
        if (defaultTranslatorId > 0 && defaultTranslatorExists) {
            self.translatorId = defaultTranslatorId;
        } else if (firstTranslatorId > 0) {
            self.translatorId = firstTranslatorId;
        }
    }
    
    // Сезоны на странице относятся только к озвучке по умолчанию
    if (self.translatorId != defaultTranslatorId) {
        self.seasonsData = @[];
    }
    
    [self normalizeSeasonAndEpisode];
    [self clearStreams];
}

- (void)updateSeasonsData:(NSArray *)seasonsData
{
    self.seasonsData = seasonsData ?: @[];
    [self normalizeSeasonAndEpisode];
}

- (void)confirmWithStreams:(NSDictionary *)streams subtitles:(NSString *)subtitles
{
    self.streams = streams;
    self.subtitles = subtitles;
    [self syncQualityWithStreams];
    self.previousSelection = nil;
    self.canFallBackToFreeTranslator = NO;
}

- (void)clearStreams
{
    self.streams = nil;
    self.subtitles = nil;
}

- (void)normalizeSeasonAndEpisode
{
    if (!self.isSeries) {
        self.season = 0;
        self.episode = 0;
        return;
    }
    
    if ([self.seasonsData count] == 0) {
        if (self.season <= 0) self.season = 1;
        if (self.episode <= 0) self.episode = 1;
        return;
    }
    
    NSDictionary *selectedSeasonData = nil;
    for (NSDictionary *seasonData in self.seasonsData) {
        if ([[seasonData objectForKey:@"id"] integerValue] == self.season) {
            selectedSeasonData = seasonData;
            break;
        }
    }
    
    if (!selectedSeasonData) {
        selectedSeasonData = [self.seasonsData objectAtIndex:0];
        self.season = [[selectedSeasonData objectForKey:@"id"] integerValue];
    }
    
    NSArray *episodes = [selectedSeasonData objectForKey:@"episodes"];
    if (![episodes isKindOfClass:[NSArray class]] || [episodes count] == 0) {
        if (self.episode <= 0) self.episode = 1;
        return;
    }
    
    BOOL episodeExists = NO;
    for (NSDictionary *episodeData in episodes) {
        if ([[episodeData objectForKey:@"id"] integerValue] == self.episode) {
            episodeExists = YES;
            break;
        }
    }
    
    if (!episodeExists) {
        self.episode = [[[episodes objectAtIndex:0] objectForKey:@"id"] integerValue];
    }
}

#pragma mark - Выбор пользователя

- (BOOL)selectTranslatorAtIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[self.translators count]) return NO;
    
    NSInteger newTranslatorId = [[[self.translators objectAtIndex:index] objectForKey:@"id"] integerValue];
    if (newTranslatorId == self.translatorId) return NO;
    
    [self rememberPreviousSelection];
    self.translatorId = newTranslatorId;
    self.seasonsData = @[];
    [self clearStreams];
    return YES;
}

- (BOOL)selectSeasonAtIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[self.seasonsData count]) return NO;
    
    NSDictionary *seasonData = [self.seasonsData objectAtIndex:index];
    self.season = [[seasonData objectForKey:@"id"] integerValue];
    NSArray *episodes = [seasonData objectForKey:@"episodes"];
    if ([episodes count] > 0) {
        self.episode = [[[episodes objectAtIndex:0] objectForKey:@"id"] integerValue];
    }
    // Ссылки прежней серии нельзя запускать под именем новой
    [self clearStreams];
    return YES;
}

- (BOOL)selectEpisodeAtIndex:(NSInteger)index
{
    NSArray *episodes = [self episodesForSelectedSeason];
    if (index < 0 || index >= (NSInteger)[episodes count]) return NO;
    
    self.episode = [[[episodes objectAtIndex:index] objectForKey:@"id"] integerValue];
    [self clearStreams];
    return YES;
}

#pragma mark - Недоступная озвучка

- (NSDictionary *)translatorWithId:(NSInteger)translatorId
{
    for (NSDictionary *translator in self.translators) {
        if ([[translator objectForKey:@"id"] integerValue] == translatorId) return translator;
    }
    return nil;
}

- (void)rememberPreviousSelection
{
    // Если предыдущая смена озвучки ещё не подтверждена, прежний рабочий выбор уже сохранён
    if (self.previousSelection) return;
    
    NSMutableDictionary *selection = [NSMutableDictionary dictionary];
    [selection setObject:@(self.translatorId) forKey:@"translatorId"];
    [selection setObject:@(self.season) forKey:@"season"];
    [selection setObject:@(self.episode) forKey:@"episode"];
    [selection setObject:self.seasonsData forKey:@"seasonsData"];
    if (self.streams) [selection setObject:self.streams forKey:@"streams"];
    if (self.subtitles) [selection setObject:self.subtitles forKey:@"subtitles"];
    self.previousSelection = selection;
}

- (BOOL)restorePreviousSelection
{
    NSDictionary *selection = self.previousSelection;
    if (!selection) return NO;
    self.previousSelection = nil;
    
    self.translatorId = [[selection objectForKey:@"translatorId"] integerValue];
    self.season = [[selection objectForKey:@"season"] integerValue];
    self.episode = [[selection objectForKey:@"episode"] integerValue];
    self.seasonsData = [selection objectForKey:@"seasonsData"];
    self.streams = [selection objectForKey:@"streams"];
    self.subtitles = [selection objectForKey:@"subtitles"];
    return YES;
}

- (NSInteger)freeTranslatorIdExcluding:(NSInteger)excludedId
{
    NSInteger firstFreeId = 0;
    for (NSDictionary *translator in self.translators) {
        NSInteger translatorId = [[translator objectForKey:@"id"] integerValue];
        if (translatorId == excludedId || [[translator objectForKey:@"premium"] boolValue]) continue;
        if (translatorId == self.defaultTranslatorId) return translatorId;
        if (firstFreeId == 0) firstFreeId = translatorId;
    }
    return firstFreeId;
}

- (BOOL)fallBackToFreeTranslator
{
    if (!self.canFallBackToFreeTranslator) return NO;
    self.canFallBackToFreeTranslator = NO;
    
    NSInteger freeTranslatorId = [self freeTranslatorIdExcluding:self.translatorId];
    if (freeTranslatorId <= 0) return NO;
    
    self.translatorId = freeTranslatorId;
    self.seasonsData = @[];
    return YES;
}

#pragma mark - Чтение

- (BOOL)isPremiumTranslator
{
    return [[[self translatorWithId:self.translatorId] objectForKey:@"premium"] boolValue];
}

- (void)syncQualityWithStreams
{
    if (!self.streams || [self.streams count] == 0) return;
    if ([self.streams objectForKey:self.quality]) return;
    
    self.quality = [HRStreamResolver bestQualityKeyFromStreams:self.streams preferredQuality:self.quality];
}

- (NSString *)bestStreamURL
{
    if (!self.streams || [self.streams count] == 0) return nil;
    if (self.quality && [self.streams objectForKey:self.quality]) {
        return [self.streams objectForKey:self.quality];
    }
    [self syncQualityWithStreams];
    return [self.streams objectForKey:self.quality];
}

- (NSString *)translatorName
{
    for (NSDictionary *t in self.translators) {
        if ([[t objectForKey:@"id"] integerValue] == self.translatorId) {
            return [t objectForKey:@"name"];
        }
    }
    return ([self.translators count] > 0) ? [[self.translators objectAtIndex:0] objectForKey:@"name"] : @"По умолчанию";
}

- (NSArray *)episodesForSelectedSeason
{
    for (NSDictionary *s in self.seasonsData) {
        if ([[s objectForKey:@"id"] integerValue] == self.season) {
            return [s objectForKey:@"episodes"];
        }
    }
    return @[];
}

- (NSArray *)availableQualities
{
    NSMutableArray *qualities = [NSMutableArray array];
    for (id key in [self.streams allKeys]) {
        if (![key isKindOfClass:[NSString class]]) continue;
        NSString *quality = (NSString *)key;
        NSString *lower = [quality lowercaseString];
        if ([lower rangeOfString:@"1080p"].location != NSNotFound && [lower rangeOfString:@"ultra"].location != NSNotFound) {
            continue;
        }
        [qualities addObject:quality];
    }
    
    [qualities sortUsingComparator:^NSComparisonResult(id a, id b) {
        NSString *qualityA = (NSString *)a;
        NSString *qualityB = (NSString *)b;
        NSInteger valueA = [qualityA integerValue];
        NSInteger valueB = [qualityB integerValue];
        if (valueA > valueB) return NSOrderedAscending;
        if (valueA < valueB) return NSOrderedDescending;
        return [qualityA compare:qualityB options:NSCaseInsensitiveSearch];
    }];
    return qualities;
}

#pragma mark - Соседняя серия

- (NSInteger)indexOfItemWithId:(NSInteger)itemId inArray:(NSArray *)items
{
    for (NSInteger i = 0; i < (NSInteger)[items count]; i++) {
        if ([[[items objectAtIndex:i] objectForKey:@"id"] integerValue] == itemId) return i;
    }
    return -1;
}

- (BOOL)findEpisodeWithOffset:(NSInteger)offset
                   fromSeason:(NSInteger)season
                      episode:(NSInteger)episode
                 targetSeason:(NSInteger *)targetSeason
                targetEpisode:(NSInteger *)targetEpisode
{
    if (!self.isSeries) return NO;
    
    NSInteger seasonIndex = [self indexOfItemWithId:season inArray:self.seasonsData];
    if (seasonIndex == -1) return NO;
    
    NSArray *episodes = [[self.seasonsData objectAtIndex:seasonIndex] objectForKey:@"episodes"];
    NSInteger episodeIndex = [self indexOfItemWithId:episode inArray:episodes];
    if (episodeIndex == -1) return NO;
    
    NSDictionary *found = nil;
    NSInteger targetIndex = episodeIndex + offset;
    if (targetIndex >= 0 && targetIndex < (NSInteger)[episodes count]) {
        found = [episodes objectAtIndex:targetIndex];
    } else {
        // Серии сезона закончились: первая серия следующего сезона или последняя предыдущего
        NSInteger targetSeasonIndex = seasonIndex + offset;
        if (targetSeasonIndex < 0 || targetSeasonIndex >= (NSInteger)[self.seasonsData count]) return NO;
        
        NSDictionary *nextSeason = [self.seasonsData objectAtIndex:targetSeasonIndex];
        NSArray *nextEpisodes = [nextSeason objectForKey:@"episodes"];
        if ([nextEpisodes count] == 0) return NO;
        
        season = [[nextSeason objectForKey:@"id"] integerValue];
        found = (offset > 0) ? [nextEpisodes objectAtIndex:0] : [nextEpisodes lastObject];
    }
    
    if (targetSeason) *targetSeason = season;
    if (targetEpisode) *targetEpisode = [[found objectForKey:@"id"] integerValue];
    return YES;
}

@end
