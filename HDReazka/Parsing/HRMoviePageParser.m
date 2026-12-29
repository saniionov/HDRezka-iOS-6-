#import "HRMoviePageParser.h"
#import "HRCatalogParser.h"
#import "HRMovie.h"

@implementation HRMoviePage
@end

@implementation HRMoviePageParser

#pragma mark - Страница фильма или сериала

+ (HRMoviePage *)parsePageHTML:(NSString *)html forMovie:(HRMovie *)movie
{
    if (!movie.movieId || [movie.movieId length] == 0) {
        NSRegularExpression *idRegex = [NSRegularExpression regularExpressionWithPattern:@"/(\\d+)-[^/]+\\.html" options:0 error:nil];
        NSTextCheckingResult *idMatch = [idRegex firstMatchInString:movie.detailURLString options:0 range:NSMakeRange(0, [movie.detailURLString length])];
        if (idMatch && idMatch.numberOfRanges > 1) {
            movie.movieId = [movie.detailURLString substringWithRange:[idMatch rangeAtIndex:1]];
        }
    }
    
    NSString *descriptionText = @"Описание отсутствует.";
    NSRange descRange = [html rangeOfString:@"class=\"b-post__description_text\">"];
    if (descRange.location != NSNotFound) {
        NSUInteger start = descRange.location + descRange.length;
        NSRange endRange = [html rangeOfString:@"</div>" options:0 range:NSMakeRange(start, html.length - start)];
        if (endRange.location != NSNotFound) {
            NSString *desc = [html substringWithRange:NSMakeRange(start, endRange.location - start)];
            desc = [desc stringByReplacingOccurrencesOfString:@"<br>" withString:@"\n"];
            desc = [desc stringByReplacingOccurrencesOfString:@"<br/>" withString:@"\n"];
            desc = [desc stringByReplacingOccurrencesOfString:@"<br />" withString:@"\n"];
            desc = [HRCatalogParser stringByStrippingTags:desc];
            descriptionText = [desc stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    
    BOOL isSeries = movie.isSeries;
    if ([html rangeOfString:@"initCDNSeriesEvents"].location != NSNotFound ||
        [html rangeOfString:@"data-season_id="].location != NSNotFound) {
        isSeries = YES;
    } else if ([html rangeOfString:@"initCDNMoviesEvents"].location != NSNotFound) {
        isSeries = NO;
    }
    movie.isSeries = isSeries;
    
    NSMutableArray *translators = [NSMutableArray array];
    NSRegularExpression *transRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+data-translator_id=['\"](\\d+)['\"][^>]*>([\\s\\S]*?)</[^>]+>"
                                                                                options:NSRegularExpressionCaseInsensitive
                                                                                  error:nil];
    NSArray *matches = [transRegex matchesInString:html options:0 range:NSMakeRange(0, html.length)];
    for (NSTextCheckingResult *m in matches) {
        NSString *tId = [html substringWithRange:[m rangeAtIndex:1]];
        NSString *rawTitle = [html substringWithRange:[m rangeAtIndex:2]];
        
        NSRegularExpression *titleAttrRegex = [NSRegularExpression regularExpressionWithPattern:@"title=['\"]([^'\"]+)['\"]" options:0 error:nil];
        NSTextCheckingResult *tm = [titleAttrRegex firstMatchInString:[html substringWithRange:m.range] options:0 range:NSMakeRange(0, m.range.length)];
        
        NSString *cleanTitle = [HRCatalogParser stringByStrippingTags:rawTitle];
        cleanTitle = [cleanTitle stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        
        if ([cleanTitle length] == 0 && tm && tm.numberOfRanges > 1) {
            cleanTitle = [[html substringWithRange:m.range] substringWithRange:[tm rangeAtIndex:1]];
        }
        
        NSInteger currentId = [tId integerValue];
        BOOL exists = NO;
        for (NSDictionary *d in translators) {
            if ([[d objectForKey:@"id"] integerValue] == currentId) {
                exists = YES;
                break;
            }
        }
        
        if (!exists) {
            // Премиальные озвучки сайт помечает классом b-prem_translator в самом теге
            NSRange openingTagRange = NSMakeRange(m.range.location, [m rangeAtIndex:2].location - m.range.location);
            BOOL isPremium = ([html rangeOfString:@"b-prem_translator" options:NSCaseInsensitiveSearch range:openingTagRange].location != NSNotFound);
            
            [translators addObject:@{
             @"id": @(currentId),
             @"name": ([cleanTitle length] > 0 ? cleanTitle : @"Озвучка"),
             @"premium": @(isPremium)
             }];
        }
    }
    
    NSInteger defaultTranslatorId = 0;
    NSRegularExpression *jsRegex = [NSRegularExpression regularExpressionWithPattern:@"initCDN(Series|Movies)Events\\s*\\(\\s*(\\d+)\\s*,\\s*(\\d+)"
                                                                             options:NSRegularExpressionCaseInsensitive
                                                                               error:nil];
    NSTextCheckingResult *jsMatch = [jsRegex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
    if (jsMatch && jsMatch.numberOfRanges > 3) {
        NSString *movieIdFromJS = [html substringWithRange:[jsMatch rangeAtIndex:2]];
        NSString *transIdFromJS = [html substringWithRange:[jsMatch rangeAtIndex:3]];
        if (!movie.movieId || [movie.movieId length] == 0) {
            movie.movieId = movieIdFromJS;
        }
        defaultTranslatorId = [transIdFromJS integerValue];
    } else if ([translators count] > 0) {
        defaultTranslatorId = [[[translators objectAtIndex:0] objectForKey:@"id"] integerValue];
    }
    
    if ([translators count] == 0 && defaultTranslatorId > 0) {
        [translators addObject:@{
         @"id": @(defaultTranslatorId),
         @"name": @"Оригинал / По умолчанию",
         @"premium": @(NO)
         }];
    }
    
    NSArray *seasonsData = [self parseSeasonsFromHTML:html episodesHTML:html];
    if ([seasonsData count] > 0) {
        isSeries = YES;
        movie.isSeries = YES;
    }
    
    HRMoviePage *page = [[HRMoviePage alloc] init];
    page.descriptionText = descriptionText;
    page.isSeries = isSeries;
    page.translators = translators;
    page.seasonsData = seasonsData;
    page.defaultTranslatorId = defaultTranslatorId;
    return page;
}

#pragma mark - Сезоны и серии

+ (NSArray *)parseSeasonsFromHTML:(NSString *)seasonsHTML episodesHTML:(NSString *)episodesHTML
{
    NSMutableArray *seasonsData = [NSMutableArray array];
    if (![seasonsHTML isKindOfClass:[NSString class]]) seasonsHTML = nil;
    if (![episodesHTML isKindOfClass:[NSString class]]) episodesHTML = nil;
    if (!seasonsHTML) return seasonsData;
    
    NSRegularExpression *seasonRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+data-(?:tab|season)(?:_sub)?_id=['\"](\\d+)['\"][^>]*>([\\s\\S]*?)</[^>]+>"
                                                                                 options:NSRegularExpressionCaseInsensitive
                                                                                   error:nil];
    NSArray *seasonMatches = [seasonRegex matchesInString:seasonsHTML options:0 range:NSMakeRange(0, seasonsHTML.length)];
    
    NSMutableDictionary *episodesBySeason = [NSMutableDictionary dictionary];
    if (episodesHTML) {
        NSRegularExpression *epLiRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+data-episode_id=['\"]\\d+['\"][^>]*>([\\s\\S]*?)</[^>]+>"
                                                                                   options:NSRegularExpressionCaseInsensitive
                                                                                     error:nil];
        NSRegularExpression *sIdAttr = [NSRegularExpression regularExpressionWithPattern:@"data-season_id=['\"](\\d+)['\"]" options:0 error:nil];
        NSRegularExpression *eIdAttr = [NSRegularExpression regularExpressionWithPattern:@"data-episode_id=['\"](\\d+)['\"]" options:0 error:nil];
        
        NSArray *epMatches = [epLiRegex matchesInString:episodesHTML options:0 range:NSMakeRange(0, episodesHTML.length)];
        for (NSTextCheckingResult *em in epMatches) {
            NSString *fullTag = [episodesHTML substringWithRange:em.range];
            NSString *innerText = [episodesHTML substringWithRange:[em rangeAtIndex:1]];
            
            NSTextCheckingResult *sm = [sIdAttr firstMatchInString:fullTag options:0 range:NSMakeRange(0, fullTag.length)];
            NSTextCheckingResult *epm = [eIdAttr firstMatchInString:fullTag options:0 range:NSMakeRange(0, fullTag.length)];
            
            if (sm && epm) {
                NSInteger sNum = [[fullTag substringWithRange:[sm rangeAtIndex:1]] integerValue];
                NSInteger eNum = [[fullTag substringWithRange:[epm rangeAtIndex:1]] integerValue];
                
                NSString *cleanEpName = [HRCatalogParser stringByStrippingTags:innerText];
                cleanEpName = [cleanEpName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                
                NSMutableArray *list = [episodesBySeason objectForKey:@(sNum)];
                if (!list) {
                    list = [NSMutableArray array];
                    [episodesBySeason setObject:list forKey:@(sNum)];
                }
                
                BOOL epExists = NO;
                for (NSDictionary *epDict in list) {
                    if ([[epDict objectForKey:@"id"] integerValue] == eNum) {
                        epExists = YES;
                        break;
                    }
                }
                
                if (!epExists) {
                    [list addObject:@{ @"id": @(eNum), @"name": cleanEpName }];
                }
            }
        }
    }
    
    for (NSTextCheckingResult *sm in seasonMatches) {
        NSInteger sId = [[seasonsHTML substringWithRange:[sm rangeAtIndex:1]] integerValue];
        NSString *rawTitle = [seasonsHTML substringWithRange:[sm rangeAtIndex:2]];
        
        NSString *cleanTitle = [HRCatalogParser stringByStrippingTags:rawTitle];
        cleanTitle = [cleanTitle stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        
        if ([cleanTitle length] == 0) {
            cleanTitle = [NSString stringWithFormat:@"Сезон %ld", (long)sId];
        }
        
        NSArray *eps = [episodesBySeason objectForKey:@(sId)];
        if (!eps) eps = @[];
        
        BOOL exists = NO;
        for (NSDictionary *s in seasonsData) {
            if ([[s objectForKey:@"id"] integerValue] == sId) {
                exists = YES;
                break;
            }
        }
        
        if (!exists) {
            [seasonsData addObject:@{
             @"id": @(sId),
             @"title": cleanTitle,
             @"episodes": eps
             }];
        }
    }
    
    return seasonsData;
}

@end
