#import <SenTestingKit/SenTestingKit.h>
#import "HRImageCache.h"

// Работает с отдельной временной папкой: постеры приложения не затрагиваются, сеть не используется
@interface HRImageCacheTests : SenTestCase
{
    NSString *_directory;
    HRImageCache *_cache;
}
@end

@implementation HRImageCacheTests

- (void)setUp
{
    [super setUp];
    _directory = [NSTemporaryDirectory() stringByAppendingPathComponent:@"hr_poster_tests"];
    [[NSFileManager defaultManager] removeItemAtPath:_directory error:NULL];
    _cache = [[HRImageCache alloc] initWithDirectory:_directory maxBytes:1000];
}

- (void)tearDown
{
    _cache = nil;
    [[NSFileManager defaultManager] removeItemAtPath:_directory error:NULL];
    [super tearDown];
}

- (NSString *)urlWithNumber:(NSInteger)number
{
    return [NSString stringWithFormat:@"https://img.example.com/i/%ld.jpg", (long)number];
}

// Файлы по 200 байт, файл с меньшим номером старше
- (void)storeFiles:(NSInteger)count
{
    for (NSInteger i = 0; i < count; i++) {
        STAssertTrue([_cache storeData:[NSMutableData dataWithLength:200] forURLString:[self urlWithNumber:i]], nil);
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSString *name in [fileManager contentsOfDirectoryAtPath:_directory error:NULL]) {
        NSString *path = [_directory stringByAppendingPathComponent:name];
        for (NSInteger i = 0; i < count; i++) {
            if (![[path lastPathComponent] isEqualToString:[self fileNameForNumber:i]]) continue;
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:1000000 + i * 100];
            [fileManager setAttributes:@{ NSFileModificationDate: date } ofItemAtPath:path error:NULL];
        }
    }
}

- (NSString *)fileNameForNumber:(NSInteger)number
{
    // Имя узнаём через отдельную папку, чтобы не повторять в тесте способ его получения
    NSString *directory = [_directory stringByAppendingString:@"_name"];
    [[NSFileManager defaultManager] removeItemAtPath:directory error:NULL];
    HRImageCache *cache = [[HRImageCache alloc] initWithDirectory:directory maxBytes:1000];
    [cache storeData:[NSMutableData dataWithLength:1] forURLString:[self urlWithNumber:number]];
    NSString *name = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL] lastObject];
    [[NSFileManager defaultManager] removeItemAtPath:directory error:NULL];
    return name;
}

- (void)testStoredPosterIsReadByAnotherInstance
{
    NSData *data = [@"poster" dataUsingEncoding:NSUTF8StringEncoding];
    STAssertNil([_cache storedDataForURLString:[self urlWithNumber:1]], nil);
    STAssertTrue([_cache storeData:data forURLString:[self urlWithNumber:1]], nil);
    
    HRImageCache *reopened = [[HRImageCache alloc] initWithDirectory:_directory maxBytes:1000];
    STAssertEqualObjects([reopened storedDataForURLString:[self urlWithNumber:1]], data, nil);
    STAssertNil([reopened storedDataForURLString:[self urlWithNumber:2]], nil);
}

- (void)testNothingIsRemovedWithinLimit
{
    [self storeFiles:5];
    [_cache trimStoredImages];
    for (NSInteger i = 0; i < 5; i++) {
        STAssertNotNil([_cache storedDataForURLString:[self urlWithNumber:i]], nil);
    }
}

- (void)testOldestPostersAreRemovedFirst
{
    // 1400 байт при лимите 1000: остаться должно не больше 900, то есть четыре новых файла
    [self storeFiles:7];
    [_cache trimStoredImages];
    for (NSInteger i = 0; i < 7; i++) {
        BOOL stored = ([_cache storedDataForURLString:[self urlWithNumber:i]] != nil);
        STAssertEquals(stored, (BOOL)(i >= 3), @"Файл %ld", (long)i);
    }
}

@end
