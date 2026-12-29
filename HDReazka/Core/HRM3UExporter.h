#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, HRM3UOpenMode) {
    HRM3UOpenModePlayer = 0,   // приложения, которые iOS связывает с типом .m3u
    HRM3UOpenModeTextFile      // приложения для обычных текстовых файлов: iFile, Telegram, редакторы, почта
};

@interface HRM3UExporter : NSObject <UIDocumentInteractionControllerDelegate>

// Сборка текста #EXTM3U
+ (NSString *)playlistContentForSingleVideoTitle:(NSString *)title
                                       urlString:(NSString *)urlString;

+ (NSString *)playlistContentForSeasonShowTitle:(NSString *)showTitle
                                    seasonTitle:(NSString *)seasonTitle
                                       episodes:(NSArray *)episodes;

// Сохранение временного .m3u файла и вызов системного меню «Открыть в...»
- (void)presentOpenInMenuWithContent:(NSString *)content
                       suggestedName:(NSString *)suggestedName
                                mode:(HRM3UOpenMode)mode
                              inView:(UIView *)view
                        errorHandler:(void (^)(NSString *errorTitle, NSString *errorMessage))errorHandler;

@end