#import <Foundation/Foundation.h>

@class HRMovie;

@interface HRCatalogParser : NSObject

// Парсинг каталога и поиска
+ (NSArray *)parseCatalogHTML:(NSString *)html;

// Удаление HTML-тегов из строки
+ (NSString *)stringByStrippingTags:(NSString *)text;

// Вспомогательный метод поиска подстроки
+ (NSString *)extractBetween:(NSString *)start and:(NSString *)end from:(NSString *)source;

@end