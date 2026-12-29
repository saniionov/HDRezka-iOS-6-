#import <Foundation/Foundation.h>

@class HRMovie;

// Результат разбора страницы фильма или сериала
@interface HRMoviePage : NSObject

@property (nonatomic, copy) NSString *descriptionText;
@property (nonatomic, assign) BOOL isSeries;
@property (nonatomic, strong) NSArray *translators;  // словари с ключами id, name и premium (NSNumber BOOL)
@property (nonatomic, strong) NSArray *seasonsData;  // словари с ключами id, title и episodes (словари с id и name)
@property (nonatomic, assign) NSInteger defaultTranslatorId;

@end

// Только разбор HTML, без обращений к сети
@interface HRMoviePageParser : NSObject

// Уточняет у movie признак сериала и заполняет movieId, если он был пустым
+ (HRMoviePage *)parsePageHTML:(NSString *)html forMovie:(HRMovie *)movie;

// Списки сезонов и серий: из страницы или из ответа сервера
+ (NSArray *)parseSeasonsFromHTML:(NSString *)seasonsHTML episodesHTML:(NSString *)episodesHTML;

@end
