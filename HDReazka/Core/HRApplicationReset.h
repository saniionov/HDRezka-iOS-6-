#import <Foundation/Foundation.h>

// Полный сброс приложения: история, избранное, загрузки, настройки, cookies и постеры
@interface HRApplicationReset : NSObject

// Возвращает NO и причину, если базу или загрузки очистить не удалось
+ (BOOL)performWithErrorMessage:(NSString **)outErrorMessage;

@end
