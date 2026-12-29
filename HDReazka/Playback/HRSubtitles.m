#import "HRSubtitles.h"
#import "HRHTTPClient.h"
#import "HRCatalogParser.h"

// Реплики могут перекрываться, но столько подряд одновременно не звучит
static const NSInteger kMaxOverlappingCues = 8;

@interface HRSubtitleCue : NSObject
@property (nonatomic, assign) NSTimeInterval start;
@property (nonatomic, assign) NSTimeInterval end;
@property (nonatomic, copy) NSString *text;
@end

@implementation HRSubtitleCue
@end

@interface HRSubtitles ()
@property (nonatomic, strong) NSArray *cues; // HRSubtitleCue по возрастанию start
@end

@implementation HRSubtitles

#pragma mark - Выбор и загрузка

+ (NSURL *)russianURLFromSource:(NSString *)source
{
    if ([source length] == 0) return nil;
    
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\\[([^\\]]+)\\]\\s*((?:https?:)?//[^,\\s\\[]+)" options:0 error:NULL];
    NSString *found = nil;
    for (NSTextCheckingResult *match in [regex matchesInString:source options:0 range:NSMakeRange(0, [source length])]) {
        NSString *language = [[source substringWithRange:[match rangeAtIndex:1]] lowercaseString];
        NSString *link = [source substringWithRange:[match rangeAtIndex:2]];
        
        // Бывают и варианты вроде «Русский (форсированные)»: они годятся, только если полных нет
        if ([language isEqualToString:@"русский"]) {
            found = link;
            break;
        }
        if (!found && [language hasPrefix:@"рус"]) found = link;
    }
    
    if ([found hasPrefix:@"//"]) found = [@"https:" stringByAppendingString:found];
    return found ? [NSURL URLWithString:found] : nil;
}

+ (void)loadFromURL:(NSURL *)url completion:(void (^)(HRSubtitles *subtitles, NSData *data))completion
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    [request setValue:kHRPublicUserAgent forHTTPHeaderField:@"User-Agent"];
    
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    [NSURLConnection sendAsynchronousRequest:request queue:queue completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSInteger statusCode = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        HRSubtitles *subtitles = nil;
        if (!error && [data length] > 0 && statusCode < 400) {
            NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!text) text = [[NSString alloc] initWithData:data encoding:NSWindowsCP1251StringEncoding];
            subtitles = [[HRSubtitles alloc] initWithText:text];
        }
        NSLog(@"[HRSubtitles] Файл: код %ld, %lu байт, реплик %lu, %@", (long)statusCode, (unsigned long)[data length], (unsigned long)[subtitles.cues count], [error localizedDescription] ?: @"без ошибок");
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(subtitles, subtitles ? data : nil);
        });
    }];
}

#pragma mark - Разбор

- (id)initWithText:(NSString *)text
{
    self = [super init];
    if (self) {
        NSMutableArray *cues = [NSMutableArray array];
        text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
        
        HRSubtitleCue *cue = nil;
        NSMutableArray *lines = nil;
        // Пустая строка в конце завершает последнюю реплику
        for (NSString *rawLine in [[text componentsSeparatedByString:@"\n"] arrayByAddingObject:@""]) {
            NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            
            NSRange arrow = [line rangeOfString:@"-->"];
            if (arrow.location != NSNotFound) {
                NSTimeInterval start = [HRSubtitles timeFromString:[line substringToIndex:arrow.location]];
                NSTimeInterval end = [HRSubtitles timeFromString:[line substringFromIndex:arrow.location + arrow.length]];
                cue = nil;
                if (start >= 0.0 && end > start) {
                    cue = [[HRSubtitleCue alloc] init];
                    cue.start = start;
                    cue.end = end;
                    lines = [NSMutableArray array];
                }
                continue;
            }
            if (!cue) continue; // заголовок, номер реплики, заметки
            
            if ([line length] > 0) {
                NSString *clean = [HRSubtitles cleanLine:line];
                if ([clean length] > 0) [lines addObject:clean];
                continue;
            }
            if ([lines count] > 0) {
                cue.text = [lines componentsJoinedByString:@"\n"];
                [cues addObject:cue];
            }
            cue = nil;
        }
        if ([cues count] == 0) return nil;
        
        [cues sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(HRSubtitleCue *first, HRSubtitleCue *second) {
            if (first.start < second.start) return NSOrderedAscending;
            if (first.start > second.start) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        _cues = cues;
    }
    return self;
}

// "01:02:03.500", "02:03.500" или "01:02:03,500", после времени могут идти настройки. -1, если это не время
+ (NSTimeInterval)timeFromString:(NSString *)string
{
    NSString *time = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    time = [[time componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] objectAtIndex:0];
    time = [time stringByReplacingOccurrencesOfString:@"," withString:@"."];
    
    NSArray *parts = [time componentsSeparatedByString:@":"];
    if ([parts count] < 2 || [parts count] > 3) return -1.0;
    
    NSTimeInterval seconds = 0.0;
    for (NSString *part in parts) {
        seconds = seconds * 60.0 + [part doubleValue];
    }
    return seconds;
}

+ (NSString *)cleanLine:(NSString *)line
{
    NSString *clean = [HRCatalogParser stringByStrippingTags:line];
    clean = [clean stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
    clean = [clean stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    clean = [clean stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    clean = [clean stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    clean = [clean stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    clean = [clean stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    return [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

#pragma mark - Поиск

- (NSString *)textAtTime:(NSTimeInterval)time
{
    // Первая реплика, которая начинается позже time
    NSInteger low = 0;
    NSInteger high = [self.cues count];
    while (low < high) {
        NSInteger middle = (low + high) / 2;
        if ([(HRSubtitleCue *)[self.cues objectAtIndex:middle] start] <= time) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    
    NSMutableArray *texts = [NSMutableArray array];
    for (NSInteger i = MAX(0, low - kMaxOverlappingCues); i < low; i++) {
        HRSubtitleCue *cue = [self.cues objectAtIndex:i];
        if (cue.end > time) [texts addObject:cue.text];
    }
    return ([texts count] > 0) ? [texts componentsJoinedByString:@"\n"] : nil;
}

@end
