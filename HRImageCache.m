#import "HRImageCache.h"
#import "HRHTTPClient.h"
#import <CommonCrypto/CommonDigest.h>

static const unsigned long long kMaxStoredBytes = 30ULL * 1024ULL * 1024ULL; // около 1000 постеров
static const NSUInteger kSavesBetweenTrims = 200;

@interface HRImageCache ()
@property (nonatomic, strong) NSCache *memoryCache;
@property (nonatomic, strong) NSOperationQueue *downloadQueue;
@property (nonatomic, strong) NSOperationQueue *diskQueue; // по одной операции: запись не мешает чтению
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, assign) unsigned long long maxBytes;
@property (nonatomic, assign) NSUInteger savesUntilTrim;   // меняется только в diskQueue
@end

@implementation HRImageCache

+ (instancetype)sharedCache
{
    static HRImageCache *_instance = nil;
    static dispatch_once_t onceToken;
    
    dispatch_once(&onceToken, ^{
        _instance = [[HRImageCache alloc] init];
    });
    
    return _instance;
}

- (id)init
{
    // Caches не попадает в резервную копию, при нехватке места iOS может очистить её сама
    NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) lastObject];
    return [self initWithDirectory:[caches stringByAppendingPathComponent:@"HRPosters"] maxBytes:kMaxStoredBytes];
}

- (id)initWithDirectory:(NSString *)directory maxBytes:(unsigned long long)maxBytes
{
    self = [super init];
    
    if (self) {
        _memoryCache = [[NSCache alloc] init];
        [_memoryCache setCountLimit:120];
        
        _downloadQueue = [[NSOperationQueue alloc] init];
        [_downloadQueue setMaxConcurrentOperationCount:4];
        
        _diskQueue = [[NSOperationQueue alloc] init];
        [_diskQueue setMaxConcurrentOperationCount:1];
        _directory = [directory copy];
        _maxBytes = maxBytes;
    }
    
    return self;
}

- (NSString *)normalizeURLString:(NSString *)urlString
{
    if (!urlString || [urlString length] == 0) {
        return @"";
    }
    
    NSString *clean = [urlString stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    
    if ([clean hasPrefix:@"//"]) {
        return [NSString stringWithFormat:@"https:%@", clean];
    }
    
    if ([clean hasPrefix:@"/"]) {
        NSString *base = [HRHTTPClient sharedClient].baseURLString;
        
        if (!base || [base length] == 0) {
            base = @"https://rezka.fi";
        }
        
        return [NSString stringWithFormat:@"%@%@", base, clean];
    }
    
    if (![clean hasPrefix:@"http://"] &&
        ![clean hasPrefix:@"https://"]) {
        return [NSString stringWithFormat:@"https://%@", clean];
    }
    
    return clean;
}

- (void)loadImageForURLString:(NSString *)rawURLString
                   completion:(void (^)(UIImage *image))completion
{
    NSString *urlString = [self normalizeURLString:rawURLString];
    
    if ([urlString length] == 0) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil);
            });
        }
        return;
    }
    
    // 1. Поиск изображения в оперативной памяти
    UIImage *memImage = [self.memoryCache objectForKey:urlString];
    
    if (memImage) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(memImage);
            });
        }
        return;
    }
    
    // 2. Поиск на диске. Очередь отдельная, чтобы не ждать медленных загрузок
    [self.diskQueue addOperationWithBlock:^{
        NSData *storedData = [self storedDataForURLString:urlString];
        UIImage *storedImage = storedData ? [UIImage imageWithData:storedData] : nil;
        if (!storedImage) {
            [self downloadImageForURLString:urlString completion:completion];
            return;
        }
        
        [self.memoryCache setObject:storedImage forKey:urlString];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(storedImage);
            }
        });
    }];
}

- (void)downloadImageForURLString:(NSString *)urlString
                       completion:(void (^)(UIImage *image))completion
{
    [self.downloadQueue addOperationWithBlock:^{
        
        NSURL *url = [NSURL URLWithString:urlString];
        
        if (!url) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion(nil);
                }
            });
            return;
        }
        
        NSMutableURLRequest *req =
        [NSMutableURLRequest requestWithURL:url
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:10.0];
        
        [req setValue:kHRPublicUserAgent
   forHTTPHeaderField:@"User-Agent"];
        
        [req setValue:@"image/jpeg,image/png,image/*;q=0.8"
   forHTTPHeaderField:@"Accept"];
        
        NSURLResponse *response = nil;
        NSError *error = nil;
        
        NSData *data = [NSURLConnection sendSynchronousRequest:req
                                             returningResponse:&response
                                                         error:&error];
        
        // 3. Проверка загруженных данных
        if (data && [data length] > 0) {
            UIImage *img = [UIImage imageWithData:data];
            
            if (img) {
                [self.memoryCache setObject:img forKey:urlString];
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) {
                        completion(img);
                    }
                });
                
                // Картинку из ответа с ошибкой не сохраняем: настоящий постер может появиться позже
                BOOL isHTTP = [response isKindOfClass:[NSHTTPURLResponse class]];
                if (isHTTP && [(NSHTTPURLResponse *)response statusCode] == 200) {
                    [self.diskQueue addOperationWithBlock:^{
                        [self saveDownloadedData:data forURLString:urlString];
                    }];
                }
                
                return;
            }
        }
        
        // 4. Ошибка загрузки: возвращаем nil
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(nil);
            }
        });
    }];
}

#pragma mark - Постеры на диске

- (NSString *)pathForURLString:(NSString *)urlString
{
    const char *bytes = [urlString UTF8String];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(bytes, (CC_LONG)strlen(bytes), digest);
    
    NSMutableString *name = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_MD5_DIGEST_LENGTH; i++) {
        [name appendFormat:@"%02x", digest[i]];
    }
    return [self.directory stringByAppendingPathComponent:name];
}

- (NSData *)storedDataForURLString:(NSString *)urlString
{
    return [NSData dataWithContentsOfFile:[self pathForURLString:urlString]];
}

- (BOOL)storeData:(NSData *)data forURLString:(NSString *)urlString
{
    // Папку могла удалить iOS или полный сброс
    [[NSFileManager defaultManager] createDirectoryAtPath:self.directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return [data writeToFile:[self pathForURLString:urlString] atomically:YES];
}

- (void)saveDownloadedData:(NSData *)data forURLString:(NSString *)urlString
{
    // Тот же постер могли одновременно запросить два экрана
    if ([[NSFileManager defaultManager] fileExistsAtPath:[self pathForURLString:urlString]]) return;
    if (![self storeData:data forURLString:urlString]) return;
    
    // Место проверяется после первой записи за запуск, затем изредка
    if (self.savesUntilTrim == 0) {
        [self trimStoredImages];
        self.savesUntilTrim = kSavesBetweenTrims;
    }
    self.savesUntilTrim--;
}

- (void)trimStoredImages
{
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSMutableArray *files = [NSMutableArray array];
    unsigned long long total = 0;
    
    for (NSString *name in [fileManager contentsOfDirectoryAtPath:self.directory error:NULL]) {
        NSString *path = [self.directory stringByAppendingPathComponent:name];
        NSDictionary *attributes = [fileManager attributesOfItemAtPath:path error:NULL];
        if (!attributes) continue;
        total += [attributes fileSize];
        [files addObject:@{
         @"path": path,
         @"size": @([attributes fileSize]),
         @"date": [attributes fileModificationDate] ?: [NSDate distantPast]
         }];
    }
    if (total <= self.maxBytes) return;
    
    [files sortUsingComparator:^NSComparisonResult(NSDictionary *first, NSDictionary *second) {
        return [(NSDate *)[first objectForKey:@"date"] compare:[second objectForKey:@"date"]];
    }];
    
    // Освобождаем с запасом, чтобы не удалять по одному файлу при каждой проверке
    unsigned long long target = self.maxBytes / 10 * 9;
    for (NSDictionary *file in files) {
        if (total <= target) break;
        if ([fileManager removeItemAtPath:[file objectForKey:@"path"] error:NULL]) {
            total -= [[file objectForKey:@"size"] unsignedLongLongValue];
        }
    }
}

- (void)clearCache
{
    [self.memoryCache removeAllObjects];
    [self.diskQueue addOperationWithBlock:^{
        [[NSFileManager defaultManager] removeItemAtPath:self.directory error:NULL];
    }];
}

@end