#import <SenTestingKit/SenTestingKit.h>
#import "HRStreamResolver.h"

@interface HRStreamResolverTests : SenTestCase
@end

@implementation HRStreamResolverTests

- (NSArray *)episodesFrom:(NSInteger)first to:(NSInteger)last
{
    NSMutableArray *episodes = [NSMutableArray array];
    for (NSInteger i = first; i <= last; i++) {
        [episodes addObject:@{ @"id": @(i), @"name": [NSString stringWithFormat:@"Серия %ld", (long)i] }];
    }
    return episodes;
}

#pragma mark - Пропущенные серии сезона

- (void)testNoMissingEpisodes
{
    NSArray *resolved = @[@{ @"episode": @2 }, @{ @"episode": @1 }];
    STAssertNil([HRStreamResolver missingEpisodesTextForList:[self episodesFrom:1 to:2] resolvedEpisodes:resolved], nil);
}

- (void)testMissingEpisodesAreListed
{
    NSArray *resolved = @[@{ @"episode": @1 }, @{ @"episode": @3 }];
    STAssertEqualObjects([HRStreamResolver missingEpisodesTextForList:[self episodesFrom:1 to:4] resolvedEpisodes:resolved],
                         @"Серия 2, Серия 4", nil);
}

- (void)testMissingEpisodeWithoutName
{
    NSArray *list = @[@{ @"id": @7, @"name": @"" }];
    STAssertEqualObjects([HRStreamResolver missingEpisodesTextForList:list resolvedEpisodes:@[]], @"Серия 7", nil);
}

- (void)testLongListOfMissingEpisodesIsShortened
{
    NSString *text = [HRStreamResolver missingEpisodesTextForList:[self episodesFrom:1 to:13] resolvedEpisodes:@[]];
    STAssertTrue([text hasSuffix:@"Серия 10 и ещё 3"], @"Получено: %@", text);
}

#pragma mark - Ссылки и качество

- (void)testStreamsFromServerString
{
    NSString *raw = @"[360p]https://a.example.com/360.mp4:hls:manifest.m3u8 or https://a.example.com/360.mp4,"
    "[720p]https://a.example.com/720.mp4 or https://b.example.com/720.mp4,"
    "[1080p]null,[1080p Ultra]https://a.example.com/ultra.mp4";
    NSDictionary *expected = @{ @"360p": @"https://a.example.com/360.mp4:hls:manifest.m3u8",
                                @"720p": @"https://a.example.com/720.mp4" };
    STAssertEqualObjects([HRStreamResolver parseStreamsFromRawURLString:raw], expected, nil);
}

- (void)testStreamsFromBadServerValues
{
    STAssertEquals([[HRStreamResolver parseStreamsFromRawURLString:nil] count], (NSUInteger)0, nil);
    STAssertEquals([[HRStreamResolver parseStreamsFromRawURLString:(NSString *)[NSNull null]] count], (NSUInteger)0, nil);
    STAssertEquals([[HRStreamResolver parseStreamsFromRawURLString:(NSString *)@(NO)] count], (NSUInteger)0, nil);
}

- (void)testBestQuality
{
    NSDictionary *streams = @{ @"360p": @"a", @"480p": @"b", @"1080p": @"c" };
    STAssertEqualObjects([HRStreamResolver bestQualityKeyFromStreams:streams preferredQuality:@"480p"], @"480p", nil);
    STAssertEqualObjects([HRStreamResolver bestQualityKeyFromStreams:streams preferredQuality:@"720p"], @"480p", @"Ближайшее качество ниже выбранного");
    STAssertEqualObjects([HRStreamResolver bestQualityKeyFromStreams:@{ @"1080p": @"c" } preferredQuality:@"360p"], @"1080p", nil);
    STAssertNil([HRStreamResolver bestQualityKeyFromStreams:@{} preferredQuality:@"720p"], nil);
}

@end
