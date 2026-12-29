#import <Foundation/Foundation.h>

@interface HRMovie : NSObject

@property (nonatomic, copy) NSString *movieId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *originalTitle;
@property (nonatomic, copy) NSString *posterURLString;
@property (nonatomic, copy) NSString *detailURLString;
@property (nonatomic, copy) NSString *info; // Год, страна, жанр
@property (nonatomic, copy) NSString *rating;
@property (nonatomic, assign) BOOL isSeries;

// Сохранённый выбор из истории или избранного
@property (nonatomic, assign) BOOL hasSavedSelection;
@property (nonatomic, assign) NSInteger savedSeason;
@property (nonatomic, assign) NSInteger savedEpisode;
@property (nonatomic, assign) NSInteger savedTranslatorId;

- (id)initWithDictionary:(NSDictionary *)dict;

@end