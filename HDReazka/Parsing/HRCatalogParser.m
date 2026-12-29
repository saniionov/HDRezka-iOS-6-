#import "HRCatalogParser.h"
#import "HRMovie.h"

@implementation HRCatalogParser

+ (NSArray *)parseCatalogHTML:(NSString *)html
{
    NSMutableArray *results = [NSMutableArray array];
    if (!html || [html length] == 0) return results;
    
    // Разбиваем по карточкам элементов
    NSArray *items = [html componentsSeparatedByString:@"class=\"b-content__inline_item\""];
    for (NSUInteger i = 1; i < [items count]; i++) {
        NSString *chunk = [items objectAtIndex:i];
        
        HRMovie *movie = [[HRMovie alloc] init];
        movie.movieId = [self extractBetween:@"data-id=\"" and:@"\"" from:chunk];
        
        // 1. Ссылка
        NSString *link = [self extractBetween:@"<a href=\"" and:@"\"" from:chunk];
        if ([link length] == 0) {
            link = [self extractBetween:@"href=\"" and:@"\"" from:chunk];
        }
        movie.detailURLString = link;
        
        // 2. Постер
        NSString *poster = [self extractBetween:@"data-original=\"" and:@"\"" from:chunk];
        if ([poster length] == 0) {
            poster = [self extractBetween:@"data-src=\"" and:@"\"" from:chunk];
        }
        if ([poster length] == 0) {
            poster = [self extractBetween:@"src=\"" and:@"\"" from:chunk];
        }
        if ([poster rangeOfString:@"spacer.gif"].location != NSNotFound) {
            poster = @"";
        }
        movie.posterURLString = poster;
        
        // 3. Название
        NSString *titleChunk = [self extractBetween:@"b-content__inline_item-link" and:@"</a>" from:chunk];
        if ([titleChunk length] > 0) {
            NSRange gtRange = [titleChunk rangeOfString:@">"];
            if (gtRange.location != NSNotFound) {
                titleChunk = [titleChunk substringFromIndex:gtRange.location + 1];
            }
        } else {
            titleChunk = [self extractBetween:@"class=\"title\">" and:@"<" from:chunk];
        }
        
        if ([titleChunk length] > 0) {
            titleChunk = [HRCatalogParser stringByStrippingTags:titleChunk];
            titleChunk = [self cleanHtmlEntities:titleChunk];
            movie.title = [titleChunk stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
        
        // 4. Год, Страна, Жанр (Метаданные)
        NSString *infoChunk = [self extractBetween:@"<div>" and:@"</div>" from:chunk];
        
        BOOL hasNoYear = ([infoChunk rangeOfString:@"19"].location == NSNotFound && [infoChunk rangeOfString:@"20"].location == NSNotFound);
        
        if ([infoChunk length] == 0 || hasNoYear) {
            infoChunk = [self extractBetween:@"class=\"misc\">" and:@"</div>" from:chunk];
            hasNoYear = ([infoChunk rangeOfString:@"19"].location == NSNotFound && [infoChunk rangeOfString:@"20"].location == NSNotFound);
        }
        
        // СТРОГАЯ ЗАЩИТА ОТ МУСОРА
        // Ищет текст строго между тегами >...<, который НАЧИНАЕТСЯ с 19xx или 20xx.
        // Исключает захват дат из URL или путей к картинкам.
        if ([infoChunk length] == 0 || hasNoYear) {
            NSRegularExpression *metaRegex = [NSRegularExpression regularExpressionWithPattern:@">\\s*((?:19|20)\\d\\d[^<]+)<" options:0 error:nil];
            NSTextCheckingResult *match = [metaRegex firstMatchInString:chunk options:0 range:NSMakeRange(0, [chunk length])];
            if (match) {
                infoChunk = [chunk substringWithRange:[match rangeAtIndex:1]];
            } else {
                infoChunk = @"";
            }
        }
        
        if ([infoChunk length] > 0) {
            infoChunk = [HRCatalogParser stringByStrippingTags:infoChunk];
            infoChunk = [self cleanHtmlEntities:infoChunk];
            movie.info = [infoChunk stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
        
        // 5. Рейтинг
        NSString *ratingChunk = [self extractBetween:@"class=\"rating\">" and:@"<" from:chunk];
        if ([ratingChunk length] == 0) {
            ratingChunk = [self extractBetween:@"<i class=\"i-fav\"></i>" and:@"<" from:chunk];
        }
        movie.rating = [ratingChunk stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        
        // 6. Определение сериала
        movie.isSeries = ([chunk rangeOfString:@"b-content__inline_item-cover--series"].location != NSNotFound ||
                          [movie.detailURLString rangeOfString:@"/series/"].location != NSNotFound);
        
        if ([movie.title length] > 0) {
            [results addObject:movie];
        }
    }
    return results;
}

+ (BOOL)catalogHTML:(NSString *)html hasPage:(NSInteger)page
{
    NSRange start = [html rangeOfString:@"class=\"b-navigation"];
    if ([html length] == 0 || start.location == NSNotFound) return NO;
    
    NSRange searchRange = NSMakeRange(start.location, [html length] - start.location);
    NSRange end = [html rangeOfString:@"</div>" options:0 range:searchRange];
    if (end.location != NSNotFound) searchRange.length = end.location - start.location;
    
    // В категориях номер стоит в пути (/page/2/), в поиске в параметре (page=2)
    NSString *pattern = [NSString stringWithFormat:@"href=[\"'][^\"']*\\bpage[/=]%ld(?!\\d)", (long)page];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    return [regex firstMatchInString:html options:0 range:searchRange] != nil;
}

+ (NSString *)pathForPage:(NSInteger)page ofPath:(NSString *)path
{
    if (page <= 1) return path;
    if ([path rangeOfString:@"?"].location != NSNotFound) {
        return [path stringByAppendingFormat:@"&page=%ld", (long)page];
    }
    NSString *slash = [path hasSuffix:@"/"] ? @"" : @"/";
    return [path stringByAppendingFormat:@"%@page/%ld/", slash, (long)page];
}

+ (NSString *)cleanHtmlEntities:(NSString *)text
{
    if (!text || [text length] == 0) return @"";
    
    NSString *cleaned = text;
    cleaned = [cleaned stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
    cleaned = [cleaned stringByReplacingOccurrencesOfString:@"$nbsp;" withString:@" "];
    cleaned = [cleaned stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    cleaned = [cleaned stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    cleaned = [cleaned stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    
    // Удаляем слово Дубляж
    NSRegularExpression *dubRegex = [NSRegularExpression regularExpressionWithPattern:@"(?i)\\bдубляж\\b[\\s,:\\-\\—]*"
                                                                              options:0
                                                                                error:nil];
    cleaned = [dubRegex stringByReplacingMatchesInString:cleaned
                                                 options:0
                                                   range:NSMakeRange(0, [cleaned length])
                                            withTemplate:@""];
    
    NSRegularExpression *spacesRegex = [NSRegularExpression regularExpressionWithPattern:@"\\s+" options:0 error:nil];
    cleaned = [spacesRegex stringByReplacingMatchesInString:cleaned options:0 range:NSMakeRange(0, [cleaned length]) withTemplate:@" "];
    
    cleaned = [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([cleaned hasPrefix:@","] || [cleaned hasPrefix:@"-"] || [cleaned hasPrefix:@"•"]) {
        cleaned = [cleaned substringFromIndex:1];
    }
    
    return [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (NSString *)stringByStrippingTags:(NSString *)text
{
    if ([text length] == 0) return @"";
    
    // Компиляция регулярного выражения дорогая, поэтому оно создаётся один раз
    static NSRegularExpression *tagRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tagRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil];
    });
    return [tagRegex stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, [text length]) withTemplate:@""];
}

+ (NSString *)extractBetween:(NSString *)start and:(NSString *)end from:(NSString *)source
{
    if (!source || !start || !end) return @"";
    NSRange startRange = [source rangeOfString:start];
    if (startRange.location == NSNotFound) return @"";
    
    NSUInteger fromIndex = startRange.location + startRange.length;
    NSRange searchRange = NSMakeRange(fromIndex, [source length] - fromIndex);
    
    NSRange endRange = [source rangeOfString:end options:0 range:searchRange];
    if (endRange.location == NSNotFound) return @"";
    
    return [source substringWithRange:NSMakeRange(fromIndex, endRange.location - fromIndex)];
}

@end