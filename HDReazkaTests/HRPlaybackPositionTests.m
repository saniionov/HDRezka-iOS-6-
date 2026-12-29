#import <SenTestingKit/SenTestingKit.h>
#import "HRDatabase.h"
#import "HRMovie.h"
#import "HRDownloadTask.h"

// Работает с отдельной базой во временной папке: история и избранное пользователя не затрагиваются
@interface HRPlaybackPositionTests : SenTestCase
{
    NSString *_path;
    HRDatabase *_database;
}
@end

@implementation HRPlaybackPositionTests

- (void)setUp
{
    [super setUp];
    _path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"hr_position_tests.sqlite"];
    [[NSFileManager defaultManager] removeItemAtPath:_path error:NULL];
    _database = [[HRDatabase alloc] initWithPath:_path];
}

- (void)tearDown
{
    [_database closeDatabase];
    _database = nil;
    [[NSFileManager defaultManager] removeItemAtPath:_path error:NULL];
    [super tearDown];
}

- (NSTimeInterval)savedPositionForSeason:(NSInteger)season episode:(NSInteger)episode
{
    HRPlaybackPosition *saved = [_database positionForMovieId:@"10" season:season episode:episode];
    return saved ? saved.position : -1.0;
}

- (void)testNothingSavedAtFirst
{
    STAssertNil([_database positionForMovieId:@"10" season:0 episode:0], nil);
}

- (void)testPositionIsSavedAndUpdated
{
    [_database savePosition:600.5 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    [_database savePosition:900.25 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    HRPlaybackPosition *saved = [_database positionForMovieId:@"10" season:0 episode:0];
    STAssertEquals(saved.position, (NSTimeInterval)900.25, nil);
    STAssertEquals(saved.duration, (NSTimeInterval)3000.0, nil);
    STAssertEqualObjects([saved positionText], @"15:00", nil);
    STAssertEqualObjects([saved durationText], @"50:00", nil);
}

- (void)testEpisodesAreIndependent
{
    [_database savePosition:100.0 duration:3000.0 forMovieId:@"10" season:1 episode:2];
    [_database savePosition:200.0 duration:3000.0 forMovieId:@"10" season:2 episode:1];
    STAssertEquals([self savedPositionForSeason:1 episode:2], (NSTimeInterval)100.0, nil);
    STAssertEquals([self savedPositionForSeason:2 episode:1], (NSTimeInterval)200.0, nil);
    STAssertEquals([self savedPositionForSeason:1 episode:1], (NSTimeInterval)-1.0, nil);
    STAssertNil([_database positionForMovieId:@"11" season:1 episode:2], nil);
}

// Видео открыли и сразу закрыли: место, сохранённое раньше, не теряется
- (void)testFirstMinuteIsIgnored
{
    [_database savePosition:59.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)-1.0, nil);
    
    [_database savePosition:60.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    [_database savePosition:0.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)60.0, nil);
}

- (void)testFinishedVideoIsForgotten
{
    [_database savePosition:2849.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)2849.0, nil);
    [_database savePosition:2850.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)-1.0, nil);
}

- (void)testUnknownDurationIsIgnored
{
    [_database savePosition:500.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    [_database savePosition:700.0 duration:0.0 forMovieId:@"10" season:0 episode:0];
    [_database savePosition:700.0 duration:NAN forMovieId:@"10" season:0 episode:0];
    [_database savePosition:NAN duration:3000.0 forMovieId:@"10" season:0 episode:0];
    [_database savePosition:700.0 duration:3000.0 forMovieId:nil season:0 episode:0];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)500.0, nil);
}

// История перезаписывается при каждом открытии, место при этом остаётся. Очистка истории удаляет и его
- (void)testHistoryAndPositions
{
    HRMovie *movie = [[HRMovie alloc] init];
    movie.movieId = @"10";
    movie.title = @"Сериал";
    movie.isSeries = YES;
    [_database savePosition:500.0 duration:3000.0 forMovieId:@"10" season:1 episode:2];
    [_database savePlaybackHistoryForMovie:movie season:@"1" episode:@"2" translatorId:@"5"];
    [_database savePlaybackHistoryForMovie:movie season:@"1" episode:@"3" translatorId:@"5"];
    STAssertEquals([self savedPositionForSeason:1 episode:2], (NSTimeInterval)500.0, nil);
    
    STAssertTrue([_database clearHistory], nil);
    STAssertEquals([[_database allHistory] count], (NSUInteger)0, nil);
    STAssertEquals([self savedPositionForSeason:1 episode:2], (NSTimeInterval)-1.0, nil);
}

- (void)testPositionSurvivesReopening
{
    [_database savePosition:500.0 duration:3000.0 forMovieId:@"10" season:0 episode:0];
    STAssertTrue([_database closeDatabase], nil);
    _database = [[HRDatabase alloc] initWithPath:_path];
    STAssertEquals([self savedPositionForSeason:0 episode:0], (NSTimeInterval)500.0, nil);
}

// Скачанный файл должен находить то же место, что и карточка
- (void)testDownloadTaskGivesMovieSeasonAndEpisode
{
    HRDownloadTask *task = [[HRDownloadTask alloc] init];
    NSString *movieId = nil;
    NSInteger season = -1;
    NSInteger episode = -1;
    
    task.taskId = @"1234_s2_e15";
    STAssertTrue([task getMovieId:&movieId season:&season episode:&episode], nil);
    STAssertEqualObjects(movieId, @"1234", nil);
    STAssertEquals(season, (NSInteger)2, nil);
    STAssertEquals(episode, (NSInteger)15, nil);
    
    task.taskId = @"77_movie";
    STAssertTrue([task getMovieId:&movieId season:&season episode:&episode], nil);
    STAssertEqualObjects(movieId, @"77", nil);
    STAssertEquals(season, (NSInteger)0, nil);
    STAssertEquals(episode, (NSInteger)0, nil);
    
    task.taskId = @"Мой фильм";
    STAssertFalse([task getMovieId:&movieId season:&season episode:&episode], nil);
    task.taskId = nil;
    STAssertFalse([task getMovieId:&movieId season:&season episode:&episode], nil);
}

@end
