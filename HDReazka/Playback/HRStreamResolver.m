#import "HRStreamResolver.h"
#import "HRHTTPClient.h"
#import "HRMovie.h"
#import "HRCatalogParser.h"
#import "HRMoviePageParser.h"

NSString * const HRStreamResolverErrorDomain = @"HRStreamResolver";

// Сервер присылает null или false вместо строки, если значения нет (например, у премиальных озвучек)
static NSString *HRStringOrNil(id value)
{
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static NSError *HRResolverError(HRStreamResolverErrorCode code, NSString *message)
{
    return [NSError errorWithDomain:HRStreamResolverErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@interface HRStreamResolver ()

+ (HRHTTPRequest *)requestStreamsWithParameters:(NSDictionary *)params
                                   parseSeasons:(BOOL)parseSeasons
                                   inBackground:(BOOL)inBackground
                                     completion:(HRStreamCompletionBlock)completion;

@end

#pragma mark - Запрос сезона

@interface HRSeasonStreamsRequest ()

@property (nonatomic, copy) NSString *movieId;
@property (nonatomic, assign) NSInteger translatorId;
@property (nonatomic, assign) NSInteger season;
@property (nonatomic, copy) NSArray *episodesList;
@property (nonatomic, copy) NSString *preferredQuality;
@property (nonatomic, copy) void (^completion)(NSArray *resolvedEpisodes);

@property (nonatomic, assign) NSUInteger nextIndex;
@property (nonatomic, strong) NSMutableArray *results;
@property (nonatomic, strong) HRHTTPRequest *currentRequest;

- (void)requestNextEpisode;

@end

@implementation HRSeasonStreamsRequest

- (void)cancel
{
    self.completion = nil;
    // Вместе с ответом освобождается и этот объект: пока идёт запрос, его удерживает только блок
    HRHTTPRequest *request = self.currentRequest;
    self.currentRequest = nil;
    [request cancel];
}

- (void)requestNextEpisode
{
    if (self.nextIndex >= [self.episodesList count]) {
        [self finish];
        return;
    }
    
    NSDictionary *epData = [self.episodesList objectAtIndex:self.nextIndex];
    self.nextIndex++;
    NSInteger epId = [[epData objectForKey:@"id"] integerValue];
    NSString *epName = [epData objectForKey:@"name"];
    
    NSDictionary *params = @{
                             @"id": self.movieId,
                             @"translator_id": @(self.translatorId),
                             @"season": @(self.season),
                             @"episode": @(epId),
                             @"favs": @"",
                             @"action": @"get_stream"
                             };
    
    self.currentRequest = [HRStreamResolver requestStreamsWithParameters:params parseSeasons:NO inBackground:YES completion:^(NSDictionary *streams, NSString *subtitles, NSArray *updatedSeasonsData, NSError *error) {
        NSString *targetQ = [HRStreamResolver bestQualityKeyFromStreams:streams preferredQuality:self.preferredQuality];
        NSString *targetURL = targetQ ? [streams objectForKey:targetQ] : nil;
        
        if (targetURL) {
            if (!self.results) self.results = [NSMutableArray array];
            [self.results addObject:@{
             @"episode": @(epId),
             @"title": epName ?: [NSString stringWithFormat:@"Серия %ld", (long)epId],
             @"url": targetURL,
             @"subtitles": subtitles ?: @""
             }];
        }
        [self requestNextEpisode];
    }];
}

- (void)finish
{
    self.currentRequest = nil;
    NSArray *sorted = [self.results sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        NSInteger e1 = [[obj1 objectForKey:@"episode"] integerValue];
        NSInteger e2 = [[obj2 objectForKey:@"episode"] integerValue];
        if (e1 < e2) return NSOrderedAscending;
        if (e1 > e2) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    
    void (^completion)(NSArray *) = self.completion;
    self.completion = nil;
    if (completion) completion(sorted ?: @[]);
}

@end

@implementation HRStreamResolver

#pragma mark - 1. Полная загрузка и разбор страницы фильма/сериала

+ (HRHTTPRequest *)fetchMoviePageDetails:(HRMovie *)movie
                   completion:(HRMoviePageDetailsCompletionBlock)completion
{
    if (!movie || !movie.detailURLString || [movie.detailURLString length] == 0) {
        if (completion) {
            NSError *err = HRResolverError(HRStreamResolverErrorBadRequest, @"Пустой URL карточки фильма");
            completion(nil, NO, @[], @[], 0, err);
        }
        return nil;
    }
    
    // Разбор идёт в фоне и меняет фильм, а этот объект в то же время читает экран.
    // Поэтому разбираем копию и переносим результат уже в главном потоке
    HRMovie *draft = [[HRMovie alloc] init];
    draft.movieId = movie.movieId;
    draft.detailURLString = movie.detailURLString;
    draft.isSeries = movie.isSeries;
    
    return [[HRHTTPClient sharedClient] GET:movie.detailURLString htmlParser:^id(NSString *html) {
        return [HRMoviePageParser parsePageHTML:html forMovie:draft];
    } completion:^(HRMoviePage *page, NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || !data) {
            if (completion) completion(nil, movie.isSeries, @[], @[], 0, error);
            return;
        }
        
        NSInteger statusCode = [response statusCode];
        if (statusCode >= 400) {
            NSString *message = [NSString stringWithFormat:@"Сервер ответил ошибкой (код %ld).", (long)statusCode];
            if (completion) completion(nil, movie.isSeries, @[], @[], 0, HRResolverError(HRStreamResolverErrorHTTPStatus, message));
            return;
        }
        
        if (!page) {
            if (completion) completion(nil, movie.isSeries, @[], @[], 0, nil);
            return;
        }
        
        movie.movieId = draft.movieId;
        movie.isSeries = draft.isSeries;
        if (completion) {
            completion(page.descriptionText, page.isSeries, page.translators, page.seasonsData, page.defaultTranslatorId, nil);
        }
    }];
}

#pragma mark - 2. Запрос потоков и сезонов (AJAX)

+ (HRHTTPRequest *)fetchStreamsForMovieId:(NSString *)movieId
                  translatorId:(NSInteger)translatorId
                        season:(NSInteger)season
                       episode:(NSInteger)episode
                      isSeries:(BOOL)isSeries
                        action:(NSString *)action
                    completion:(HRStreamCompletionBlock)completion
{
    return [self fetchStreamsForMovieId:movieId
                           translatorId:translatorId
                                 season:season
                                episode:episode
                               isSeries:isSeries
                                 action:action
                           inBackground:NO
                             completion:completion];
}

+ (HRHTTPRequest *)fetchStreamsForMovieId:(NSString *)movieId
                  translatorId:(NSInteger)translatorId
                        season:(NSInteger)season
                       episode:(NSInteger)episode
                      isSeries:(BOOL)isSeries
                        action:(NSString *)action
                  inBackground:(BOOL)inBackground
                    completion:(HRStreamCompletionBlock)completion
{
    if (!movieId || [movieId length] == 0) {
        if (completion) completion(nil, nil, nil, HRResolverError(HRStreamResolverErrorBadRequest, @"Не удалось определить ID фильма."));
        return nil;
    }
    
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:movieId forKey:@"id"];
    [params setObject:@(translatorId) forKey:@"translator_id"];
    [params setObject:@"" forKey:@"favs"];
    [params setObject:action forKey:@"action"];
    
    if (isSeries) {
        if (season > 0) [params setObject:@(season) forKey:@"season"];
        if (episode > 0) [params setObject:@(episode) forKey:@"episode"];
    }
    
    return [self requestStreamsWithParameters:params parseSeasons:isSeries inBackground:inBackground completion:completion];
}

// Общий запрос ссылок и разбор ответа. parseSeasons: нужны ли сезоны и серии из этого же ответа
+ (HRHTTPRequest *)requestStreamsWithParameters:(NSDictionary *)params
                        parseSeasons:(BOOL)parseSeasons
                        inBackground:(BOOL)inBackground
                          completion:(HRStreamCompletionBlock)completion
{
    HRHTTPClientCompletionBlock handler = ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || !data) {
            if (completion) completion(nil, nil, nil, error);
            return;
        }
        
        NSError *jsonErr = nil;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
        
        if (jsonErr || !json || ![json isKindOfClass:[NSDictionary class]]) {
            if (completion) completion(nil, nil, nil, HRResolverError(HRStreamResolverErrorBadResponse, @"Некорректный ответ сервера."));
            return;
        }
        
        NSString *serverMessage = [HRCatalogParser stringByStrippingTags:HRStringOrNil([json objectForKey:@"message"])];
        serverMessage = [serverMessage stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        
        if (![self isSuccessfulResponse:json]) {
            NSString *message = ([serverMessage length] > 0) ? serverMessage : @"Сервер отклонил запрос.";
            if (completion) completion(nil, nil, nil, HRResolverError(HRStreamResolverErrorServerRefused, message));
            return;
        }
        
        NSString *urlStr = HRStringOrNil([json objectForKey:@"url"]);
        NSString *subStr = HRStringOrNil([json objectForKey:@"subtitle"]);
        NSString *episodesHTML = HRStringOrNil([json objectForKey:@"episodes"]);
        NSString *seasonsHTML = HRStringOrNil([json objectForKey:@"seasons"]);
        
        NSDictionary *streams = [self parseStreamsFromRawURLString:urlStr];
        NSArray *updatedSeasons = nil;
        
        if (parseSeasons && (seasonsHTML || episodesHTML)) {
            updatedSeasons = [HRMoviePageParser parseSeasonsFromHTML:seasonsHTML episodesHTML:episodesHTML];
        }
        
        if ([streams count] == 0 && [updatedSeasons count] == 0) {
            NSString *message = ([serverMessage length] > 0) ? serverMessage : @"Сервер не вернул ссылки на видео.";
            if (completion) completion(nil, nil, nil, HRResolverError(HRStreamResolverErrorNoStreams, message));
            return;
        }
        
        if (completion) completion(streams, subStr, updatedSeasons, nil);
    };
    
    HRHTTPClient *client = [HRHTTPClient sharedClient];
    return inBackground
    ? [client backgroundPOST:@"/ajax/get_cdn_series/" parameters:params completion:handler]
    : [client POST:@"/ajax/get_cdn_series/" parameters:params completion:handler];
}

+ (BOOL)isSuccessfulResponse:(id)json
{
    if (![json isKindOfClass:[NSDictionary class]]) return NO;
    id success = [json objectForKey:@"success"];
    return [success respondsToSelector:@selector(boolValue)] && [success boolValue];
}

#pragma mark - 3. Получение полного сезона (для скачивания / M3U)

+ (HRSeasonStreamsRequest *)fetchSeasonEpisodeStreamsForMovieId:(NSString *)movieId
                               translatorId:(NSInteger)translatorId
                                     season:(NSInteger)season
                               episodesList:(NSArray *)episodesList
                           preferredQuality:(NSString *)preferredQuality
                                 completion:(void (^)(NSArray *resolvedEpisodes))completion
{
    if (!episodesList || [episodesList count] == 0) {
        if (completion) completion(nil);
        return nil;
    }
    
    HRSeasonStreamsRequest *request = [[HRSeasonStreamsRequest alloc] init];
    request.movieId = movieId;
    request.translatorId = translatorId;
    request.season = season;
    request.episodesList = episodesList;
    request.preferredQuality = preferredQuality;
    request.completion = completion;
    [request requestNextEpisode];
    return request;
}

// Серии сезона, на которые не пришли ссылки: «Серия 3, Серия 7». Если получены все, возвращает nil
+ (NSString *)missingEpisodesTextForList:(NSArray *)episodesList resolvedEpisodes:(NSArray *)resolvedEpisodes
{
    static const NSUInteger kMaxNames = 10;
    
    NSMutableSet *resolvedIds = [NSMutableSet set];
    for (NSDictionary *episode in resolvedEpisodes) {
        [resolvedIds addObject:@([[episode objectForKey:@"episode"] integerValue])];
    }
    
    NSMutableArray *names = [NSMutableArray array];
    NSUInteger missingCount = 0;
    for (NSDictionary *episode in episodesList) {
        NSInteger episodeId = [[episode objectForKey:@"id"] integerValue];
        if ([resolvedIds containsObject:@(episodeId)]) continue;
        
        missingCount++;
        if ([names count] < kMaxNames) {
            NSString *name = [episode objectForKey:@"name"];
            [names addObject:([name length] > 0) ? name : [NSString stringWithFormat:@"Серия %ld", (long)episodeId]];
        }
    }
    if (missingCount == 0) return nil;
    
    NSString *text = [names componentsJoinedByString:@", "];
    if (missingCount > [names count]) {
        text = [text stringByAppendingFormat:@" и ещё %lu", (unsigned long)(missingCount - [names count])];
    }
    return text;
}

#pragma mark - 4. Предварительное разрешение редиректа балансировщика CDN

+ (void)resolveDirectMediaURL:(NSString *)rawURL completion:(void (^)(NSString *resolvedURL))completion
{
    if (!rawURL || [rawURL length] == 0) {
        if (completion) completion(rawURL);
        return;
    }
    
    // Если ссылка уже указывает на конечную ноду (например, orange.stream... или lilac.stream...)
    if ([rawURL rangeOfString:@"stream.voidboost.one"].location == NSNotFound ||
        [rawURL rangeOfString:@"//stream.voidboost.one"].location == NSNotFound) {
        if (completion) completion(rawURL);
        return;
    }
    
    NSURL *targetURL = [NSURL URLWithString:rawURL];
    if (!targetURL) {
        if (completion) completion(rawURL);
        return;
    }
    
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:targetURL
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:5.0];
    [req setHTTPMethod:@"HEAD"];
    [req setValue:@"Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:120.0) Gecko/20100101 Firefox/120.0" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"https://rezka.ag/" forHTTPHeaderField:@"Referer"];
    
    [NSURLConnection sendAsynchronousRequest:req
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
                               NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
                               NSString *finalURL = [httpResponse.URL absoluteString];
                               
                               // 1. Проверяем авто-редирект NSURLConnection
                               if (finalURL && [finalURL rangeOfString:@"stream.voidboost.one"].location != NSNotFound &&
                                   [finalURL rangeOfString:@"//stream.voidboost.one"].location == NSNotFound) {
                                   NSLog(@"[HRStreamResolver] Балансировщик перенаправил на ноду: %@", finalURL);
                                   if (completion) completion(finalURL);
                                   return;
                               }
                               
                               // 2. Проверяем заголовок Location вручную
                               NSDictionary *headers = [httpResponse allHeaderFields];
                               NSString *location = [headers objectForKey:@"Location"] ?: [headers objectForKey:@"location"];
                               if (location && [location length] > 0) {
                                   NSLog(@"[HRStreamResolver] Извлечен заголовок Location: %@", location);
                                   if (completion) completion(location);
                                   return;
                               }
                               
                               if (completion) completion(rawURL);
                           }];
}

#pragma mark - Вспомогательные парсеры URL

+ (NSDictionary *)parseStreamsFromRawURLString:(NSString *)rawString
{
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    rawString = HRStringOrNil(rawString);
    if ([rawString length] == 0) return result;
    
    NSString *trashPattern = @"\\/\\/([a-zA-Z0-9]{2,10})\\.([a-zA-Z0-9]{2,10})\\.([a-zA-Z0-9]{2,10})\\.([a-zA-Z0-9]{2,10})\\/";
    NSString *cleanString = [self removeTrashStrings:rawString usingPattern:trashPattern];
    
    NSArray *parts = [cleanString componentsSeparatedByString:@","];
    for (NSString *part in parts) {
        NSArray *kv = [part componentsSeparatedByString:@"]"];
        if ([kv count] == 2) {
            NSString *qRaw = [kv objectAtIndex:0];
            NSString *uRaw = [kv objectAtIndex:1];
            
            NSString *quality = [qRaw stringByReplacingOccurrencesOfString:@"[" withString:@""];
            quality = [quality stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            
            NSArray *allowedQualities = @[@"360p", @"480p", @"720p", @"1080p"];
            if (![allowedQualities containsObject:quality]) {
                continue;
            }
            
            NSArray *urls = [uRaw componentsSeparatedByString:@" or "];
            NSString *finalURL = nil;
            if ([urls count] > 0) {
                finalURL = [urls objectAtIndex:0];
            }
            finalURL = [finalURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            
            // Недоступное качество сервер может отдать пустым или словом null
            if ([finalURL length] > 0 && ![finalURL isEqualToString:@"null"] && ![finalURL isEqualToString:@"false"]) {
                [result setObject:finalURL forKey:quality];
            }
        }
    }
    
    return result;
}

+ (NSString *)removeTrashStrings:(NSString *)input usingPattern:(NSString *)pattern
{
    if (!input || [input length] == 0) return input;
    if ([input rangeOfString:@"#h"].location == NSNotFound) return input;
    
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSMutableString *mutableInput = [input mutableCopy];
    
    NSInteger safetyCounter = 0;
    while (safetyCounter < 50) {
        safetyCounter++;
        NSRange searchRange = NSMakeRange(0, mutableInput.length);
        NSTextCheckingResult *match = [regex firstMatchInString:mutableInput options:0 range:searchRange];
        if (!match) break;
        
        NSString *trashPart = [mutableInput substringWithRange:match.range];
        NSString *replacement = [self decodeTrashString:trashPart];
        [mutableInput replaceCharactersInRange:match.range withString:replacement];
    }
    
    NSString *clean = [mutableInput stringByReplacingOccurrencesOfString:@"//_//" withString:@"//"];
    return clean;
}

+ (NSString *)decodeTrashString:(NSString *)trash
{
    NSString *clean = [trash stringByReplacingOccurrencesOfString:@"/" withString:@""];
    clean = [clean stringByReplacingOccurrencesOfString:@"." withString:@""];
    
    if ([clean length] == 0) return @"";
    
    NSString *plistStr = [NSString stringWithFormat:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><data>%@</data></plist>", clean];
    NSData *plistData = [plistStr dataUsingEncoding:NSUTF8StringEncoding];
    
    NSData *data = [NSPropertyListSerialization propertyListFromData:plistData
                                                    mutabilityOption:NSPropertyListImmutable
                                                              format:NULL
                                                    errorDescription:NULL];
    if (!data) return @"";
    
    NSString *decoded = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return decoded ?: @"";
}

+ (NSString *)bestQualityKeyFromStreams:(NSDictionary *)streams preferredQuality:(NSString *)preferred
{
    if (!streams || [streams count] == 0) return nil;
    if (preferred && [streams objectForKey:preferred]) {
        return preferred;
    }
    
    NSArray *order = @[@"1080p", @"720p", @"480p", @"360p"];
    
    if (preferred) {
        NSUInteger pIdx = [order indexOfObject:preferred];
        if (pIdx != NSNotFound) {
            for (NSUInteger i = pIdx; i < [order count]; i++) {
                NSString *q = [order objectAtIndex:i];
                if ([streams objectForKey:q]) return q;
            }
        }
    }
    
    for (NSString *q in order) {
        if ([streams objectForKey:q]) return q;
    }
    
    for (NSString *key in [streams allKeys]) {
        return key;
    }
    return nil;
}

@end