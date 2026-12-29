#import <SenTestingKit/SenTestingKit.h>
#import "HRMovieSelection.h"

@interface HRMovieSelectionTests : SenTestCase
@property (nonatomic, strong) HRMovieSelection *selection;
@end

@implementation HRMovieSelectionTests

#pragma mark - Данные для тестов

- (NSDictionary *)translator:(NSInteger)translatorId name:(NSString *)name premium:(BOOL)premium
{
    return @{ @"id": @(translatorId), @"name": name, @"premium": @(premium) };
}

- (NSArray *)translators
{
    return @[[self translator:10 name:@"Премиум" premium:YES],
             [self translator:20 name:@"Студия" premium:NO],
             [self translator:30 name:@"Дубляж" premium:NO]];
}

- (NSDictionary *)season:(NSInteger)seasonId episodes:(NSInteger)count
{
    NSMutableArray *episodes = [NSMutableArray array];
    for (NSInteger i = 1; i <= count; i++) {
        [episodes addObject:@{ @"id": @(i), @"name": [NSString stringWithFormat:@"Серия %ld", (long)i] }];
    }
    return @{ @"id": @(seasonId), @"title": [NSString stringWithFormat:@"Сезон %ld", (long)seasonId], @"episodes": episodes };
}

- (NSArray *)seasons
{
    return @[[self season:1 episodes:3], [self season:2 episodes:2]];
}

- (void)setUp
{
    [super setUp];
    self.selection = [[HRMovieSelection alloc] init];
    self.selection.season = 1;
    self.selection.episode = 1;
    self.selection.quality = @"720p";
}

- (void)openSeriesWithTranslator:(NSInteger)translatorId season:(NSInteger)season episode:(NSInteger)episode
{
    self.selection.translatorId = translatorId;
    self.selection.season = season;
    self.selection.episode = episode;
    [self.selection applyPageWithSeries:YES translators:[self translators] seasonsData:[self seasons] defaultTranslatorId:30];
}

- (void)checkSeason:(NSInteger)season episode:(NSInteger)episode
{
    STAssertEquals(self.selection.season, season, @"Сезон");
    STAssertEquals(self.selection.episode, episode, @"Серия");
}

#pragma mark - Открытие карточки

- (void)testDefaultTranslatorIsUsedWithoutHistory
{
    [self openSeriesWithTranslator:0 season:1 episode:1];
    STAssertEquals(self.selection.translatorId, (NSInteger)30, nil);
    STAssertEqualObjects([self.selection translatorName], @"Дубляж", nil);
    STAssertEquals([self.selection.seasonsData count], (NSUInteger)2, nil);
}

- (void)testSavedSelectionIsKept
{
    [self openSeriesWithTranslator:30 season:2 episode:2];
    STAssertEquals(self.selection.translatorId, (NSInteger)30, nil);
    [self checkSeason:2 episode:2];
}

- (void)testSavedTranslatorNeedsItsOwnSeasons
{
    [self openSeriesWithTranslator:20 season:5 episode:7];
    STAssertEquals(self.selection.translatorId, (NSInteger)20, nil);
    STAssertEquals([self.selection.seasonsData count], (NSUInteger)0, @"Сезоны страницы относятся к другой озвучке");
    [self checkSeason:5 episode:7];
}

- (void)testMissingTranslatorIsReplaced
{
    [self openSeriesWithTranslator:99 season:1 episode:1];
    STAssertEquals(self.selection.translatorId, (NSInteger)30, nil);
    
    self.selection.translatorId = 99;
    [self.selection applyPageWithSeries:YES translators:[self translators] seasonsData:nil defaultTranslatorId:0];
    STAssertEquals(self.selection.translatorId, (NSInteger)10, @"Без озвучки по умолчанию берётся первая");
}

- (void)testMissingSeasonAndEpisodeAreReplaced
{
    [self openSeriesWithTranslator:30 season:9 episode:3];
    [self checkSeason:1 episode:3];
    [self openSeriesWithTranslator:30 season:2 episode:9];
    [self checkSeason:2 episode:1];
}

- (void)testFilmHasNoSeason
{
    [self.selection applyPageWithSeries:NO translators:[self translators] seasonsData:nil defaultTranslatorId:30];
    [self checkSeason:0 episode:0];
}

#pragma mark - Выбор в списках

- (void)testSelectingSeasonAndEpisode
{
    [self openSeriesWithTranslator:30 season:1 episode:3];
    [self.selection confirmWithStreams:@{ @"720p": @"u" } subtitles:nil];
    
    STAssertTrue([self.selection selectSeasonAtIndex:1], nil);
    [self checkSeason:2 episode:1];
    STAssertNil(self.selection.streams, @"Ссылка прежней серии должна сброситься");
    
    [self.selection confirmWithStreams:@{ @"720p": @"u" } subtitles:nil];
    STAssertTrue([self.selection selectEpisodeAtIndex:1], nil);
    [self checkSeason:2 episode:2];
    STAssertNil(self.selection.streams, nil);
}

- (void)testWrongIndexChangesNothing
{
    [self openSeriesWithTranslator:30 season:1 episode:2];
    STAssertFalse([self.selection selectTranslatorAtIndex:-1], nil);
    STAssertFalse([self.selection selectTranslatorAtIndex:3], nil);
    STAssertFalse([self.selection selectTranslatorAtIndex:2], @"Та же озвучка");
    STAssertFalse([self.selection selectSeasonAtIndex:2], nil);
    STAssertFalse([self.selection selectEpisodeAtIndex:-1], nil);
    STAssertFalse([self.selection selectEpisodeAtIndex:3], nil);
    [self checkSeason:1 episode:2];
}

#pragma mark - Недоступная озвучка

- (void)testFailedTranslatorReturnsWorkingOne
{
    [self openSeriesWithTranslator:30 season:2 episode:2];
    [self.selection confirmWithStreams:@{ @"720p": @"рабочая" } subtitles:@"субтитры"];
    
    // Две смены подряд: вернуться нужно к той, что работала
    STAssertTrue([self.selection selectTranslatorAtIndex:1], nil);
    STAssertEquals([self.selection.seasonsData count], (NSUInteger)0, nil);
    STAssertTrue([self.selection selectTranslatorAtIndex:0], nil);
    STAssertTrue([self.selection isPremiumTranslator], nil);
    
    STAssertTrue([self.selection restorePreviousSelection], nil);
    STAssertEquals(self.selection.translatorId, (NSInteger)30, nil);
    [self checkSeason:2 episode:2];
    STAssertEquals([self.selection.seasonsData count], (NSUInteger)2, nil);
    STAssertEqualObjects([self.selection bestStreamURL], @"рабочая", nil);
    STAssertEqualObjects(self.selection.subtitles, @"субтитры", nil);
    STAssertFalse([self.selection restorePreviousSelection], @"Второй раз возвращать нечего");
}

- (void)testConfirmedTranslatorIsNotRolledBack
{
    [self openSeriesWithTranslator:30 season:1 episode:1];
    [self.selection selectTranslatorAtIndex:1];
    [self.selection confirmWithStreams:@{ @"720p": @"u" } subtitles:nil];
    STAssertFalse([self.selection restorePreviousSelection], nil);
    STAssertEquals(self.selection.translatorId, (NSInteger)20, nil);
}

- (void)testUnavailableTranslatorFromHistoryIsReplacedOnce
{
    [self openSeriesWithTranslator:10 season:1 episode:1];
    STAssertTrue([self.selection fallBackToFreeTranslator], nil);
    STAssertEquals(self.selection.translatorId, (NSInteger)30, @"Первой пробуется озвучка по умолчанию");
    STAssertFalse([self.selection fallBackToFreeTranslator], @"Только один раз");
    
    [self openSeriesWithTranslator:30 season:1 episode:1];
    STAssertTrue([self.selection fallBackToFreeTranslator], nil);
    STAssertEquals(self.selection.translatorId, (NSInteger)20, @"Премиальная не подходит");
}

#pragma mark - Качество

- (void)testQualityFollowsAvailableStreams
{
    NSDictionary *streams = @{ @"360p": @"a", @"480p": @"b", @"1080p Ultra": @"c" };
    NSArray *expected = @[@"480p", @"360p"];
    [self.selection confirmWithStreams:streams subtitles:nil];
    STAssertEqualObjects(self.selection.quality, @"480p", nil);
    STAssertEqualObjects([self.selection bestStreamURL], @"b", nil);
    STAssertEqualObjects([self.selection availableQualities], expected, nil);
    
    [self.selection clearStreams];
    STAssertNil([self.selection bestStreamURL], nil);
}

#pragma mark - Соседняя серия

- (void)checkOffset:(NSInteger)offset fromSeason:(NSInteger)season episode:(NSInteger)episode givesSeason:(NSInteger)expectedSeason episode:(NSInteger)expectedEpisode
{
    NSInteger foundSeason = -1;
    NSInteger foundEpisode = -1;
    BOOL found = [self.selection findEpisodeWithOffset:offset fromSeason:season episode:episode targetSeason:&foundSeason targetEpisode:&foundEpisode];
    STAssertEquals(found, (BOOL)(expectedSeason > 0), nil);
    if (!found) return;
    STAssertEquals(foundSeason, expectedSeason, nil);
    STAssertEquals(foundEpisode, expectedEpisode, nil);
}

- (void)testNeighbourEpisode
{
    [self openSeriesWithTranslator:30 season:1 episode:1];
    [self checkOffset:1 fromSeason:1 episode:2 givesSeason:1 episode:3];
    [self checkOffset:-1 fromSeason:1 episode:2 givesSeason:1 episode:1];
    [self checkOffset:1 fromSeason:1 episode:3 givesSeason:2 episode:1];
    [self checkOffset:-1 fromSeason:2 episode:1 givesSeason:1 episode:3];
    [self checkOffset:1 fromSeason:2 episode:2 givesSeason:0 episode:0];
    [self checkOffset:-1 fromSeason:1 episode:1 givesSeason:0 episode:0];
    [self checkOffset:1 fromSeason:7 episode:1 givesSeason:0 episode:0];
    [self checkSeason:1 episode:1];
}

@end
