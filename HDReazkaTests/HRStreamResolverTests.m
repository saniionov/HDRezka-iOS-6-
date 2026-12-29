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

@end
