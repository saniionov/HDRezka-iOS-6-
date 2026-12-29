#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface HRImageCache : NSObject

+ (instancetype)sharedCache;

// Папка и лимит нужны тестам, приложение пользуется sharedCache
- (id)initWithDirectory:(NSString *)directory maxBytes:(unsigned long long)maxBytes;

- (void)loadImageForURLString:(NSString *)urlString completion:(void (^)(UIImage *image))completion;

#pragma mark - Постеры на диске

// Каждый постер записывается один раз и потом только читается. Методы вызываются из фоновой очереди
- (NSData *)storedDataForURLString:(NSString *)urlString;
- (BOOL)storeData:(NSData *)data forURLString:(NSString *)urlString;

// Если постеры заняли больше лимита, удаляет самые старые
- (void)trimStoredImages;

// Очищает постеры в памяти и на диске (вызывается при полном сбросе приложения)
- (void)clearCache;

@end