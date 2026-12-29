#import <Foundation/Foundation.h>
#import "HRDownloadTask.h"

#define kHRDownloadProgressNotification @"kHRDownloadProgressNotification"
#define kHRDownloadFinishedNotification @"kHRDownloadFinishedNotification"

// Настройка «Скачивать субтитры», по умолчанию выключена. С кнопкой «СУБ» в плеере не связана
#define kHRDownloadSubtitlesKey @"HR_DOWNLOAD_SUBTITLES"

typedef NS_ENUM(NSInteger, HRDownloadIndicatorState) {
    HRDownloadIndicatorStateIdle = 0,       // Серый (нет активных закачек и ошибок)
    HRDownloadIndicatorStateDownloading = 1, // Зелёный (идёт скачивание)
    HRDownloadIndicatorStateFailed = 2       // Красный (ошибка скачивания)
};

@interface HRDownloadManager : NSObject

+ (HRDownloadManager *)sharedManager;

@property (nonatomic, strong, readonly) NSArray *tasks;
@property (nonatomic, assign, readonly) HRDownloadIndicatorState indicatorState;

// Добавление задачи на скачивание. subtitles — строка с субтитрами из ответа сайта.
// Если видео уже скачано, докачиваются только недостающие субтитры.
// Субтитры скачиваются, если это включено в настройках
- (void)downloadMovieTitle:(NSString *)title
                  subtitle:(NSString *)subtitle
                 urlString:(NSString *)urlString
                 subtitles:(NSString *)subtitles
                    taskId:(NSString *)taskId
              translatorId:(NSInteger)translatorId
                   quality:(NSString *)quality;

// Управление задачей
- (void)pauseTask:(HRDownloadTask *)task;
- (void)resumeTask:(HRDownloadTask *)task;
- (void)cancelTask:(HRDownloadTask *)task;

// Массовое управление очередью (НОВЫЕ КНОПКИ)
- (void)pauseAllTasks;
- (void)resumeAllTasks;

// Удалить все загрузки
- (BOOL)clearAllDownloads;

// Папка с загрузками в Documents
- (NSString *)downloadsDirectory;

@end