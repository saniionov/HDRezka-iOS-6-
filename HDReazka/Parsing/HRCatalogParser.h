#import <Foundation/Foundation.h>

@class HRMovie;

@interface HRCatalogParser : NSObject

// Парсинг каталога и поиска
+ (NSArray *)parseCatalogHTML:(NSString *)html;

// YES, если в списке страниц под каталогом есть ссылка на страницу с этим номером
+ (BOOL)catalogHTML:(NSString *)html hasPage:(NSInteger)page;

// Адрес страницы списка: "/films/" -> "/films/page/2/", поиск -> "...&page=2"
+ (NSString *)pathForPage:(NSInteger)page ofPath:(NSString *)path;

// Удаление HTML-тегов из строки
+ (NSString *)stringByStrippingTags:(NSString *)text;

// Вспомогательный метод поиска подстроки
+ (NSString *)extractBetween:(NSString *)start and:(NSString *)end from:(NSString *)source;

@end