#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, HRDownloadStatus) {
    HRDownloadStatusWaiting = 0,
    HRDownloadStatusDownloading,
    HRDownloadStatusPaused,
    HRDownloadStatusFinished,
    HRDownloadStatusFailed
};

@interface HRDownloadTask : NSObject

@property (nonatomic, copy) NSString *taskId;         // Уникальный ID ("movie_1234_s1_e2")
@property (nonatomic, copy) NSString *title;          // Название фильма / сериала
@property (nonatomic, copy) NSString *subtitle;       // "Сезон 1, Серия 2 (Дубляж)"
@property (nonatomic, copy) NSString *remoteURLString;// Прямая ссылка на MP4
@property (nonatomic, copy) NSString *localFilePath;  // Путь сохранения на накопителе
@property (nonatomic, copy) NSString *subtitlesURLString; // Русские субтитры, пусто, если их нет
@property (nonatomic, assign) HRDownloadStatus status;
@property (nonatomic, assign) long long totalBytes;
@property (nonatomic, assign) long long downloadedBytes;
@property (nonatomic, assign) float progress;         // 0.0 .. 1.0

// Нужны, чтобы заново запросить ссылку: ссылки CDN со временем перестают работать
@property (nonatomic, assign) NSInteger translatorId;
@property (nonatomic, copy) NSString *quality;

@property (nonatomic, copy) NSString *errorText;      // Причина ошибки для списка загрузок
@property (nonatomic, assign) BOOL linkRefreshAttempted; // Ссылка уже обновлялась в этой попытке
@property (nonatomic, assign) NSTimeInterval lastProgressTime; // Когда экраны в последний раз узнали о прогрессе

// Субтитры лежат рядом с видео под тем же именем: "Название (1234_movie).vtt". Файла может и не быть
- (NSString *)subtitlesFilePath;

// Разбирает taskId: "1234_movie" (сезон и серия 0) или "1234_s1_e2".
// NO, если файл назван иначе и фильм определить нельзя
- (BOOL)getMovieId:(NSString **)movieId season:(NSInteger *)season episode:(NSInteger *)episode;

@end