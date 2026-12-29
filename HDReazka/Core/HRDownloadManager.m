#import "HRDownloadManager.h"
#import "HRHTTPClient.h"
#import "HRStreamResolver.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>
#import <limits.h>

#define kMaxConcurrentDownloads 2
#define kHRMetadataStoreKey @"HRDownloadMetadata"

typedef int32_t IOReturn;
typedef uint32_t IOPMAssertionID;
typedef uint32_t IOPMAssertionLevel;

#define kIOPMAssertionTypePreventUserIdleSystemSleep CFSTR("PreventUserIdleSystemSleep")
#define kIOPMAssertionLevelOn 255

static IOReturn (*pfn_IOPMAssertionCreateWithName)(CFStringRef, IOPMAssertionLevel, CFStringRef, IOPMAssertionID *) = NULL;
static IOReturn (*pfn_IOPMAssertionRelease)(IOPMAssertionID) = NULL;

@interface HRDownloadManager () <NSURLConnectionDataDelegate>

@property (nonatomic, strong) NSMutableArray *internalTasks;
@property (nonatomic, strong) NSMutableDictionary *activeConnections;
@property (nonatomic, strong) NSMutableDictionary *fileHandles;
@property (nonatomic, assign) IOPMAssertionID powerAssertion;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
@property (nonatomic, strong) NSMutableArray *waitingTaskIDs;
// taskId -> уникальный объект запроса: пока ссылка обновляется, задача занимает место в очереди
@property (nonatomic, strong) NSMutableDictionary *linkRequests;

// Бесконечный фоновый аудиоплеер для обхода 10-минутного лимита
@property (nonatomic, strong) AVAudioPlayer *silentAudioPlayer;
@property (nonatomic, assign) BOOL audioSessionActivated;

@end

@implementation HRDownloadManager

+ (HRDownloadManager *)sharedManager
{
    static HRDownloadManager *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[HRDownloadManager alloc] init];
    });
    return _instance;
}

- (id)init
{
    self = [super init];
    if (self) {
        _internalTasks = [[NSMutableArray alloc] init];
        _activeConnections = [[NSMutableDictionary alloc] init];
        _fileHandles = [[NSMutableDictionary alloc] init];
        _waitingTaskIDs = [[NSMutableArray alloc] init];
        _linkRequests = [[NSMutableDictionary alloc] init];
        _powerAssertion = 0;
        _bgTask = UIBackgroundTaskInvalid;
        
        NSString *dir = [self downloadsDirectory];
        if (![[NSFileManager defaultManager] fileExistsAtPath:dir]) {
            [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];
        }
        
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleBackgroundAudioSettingChange:) name:@"HRBackgroundAudioSettingChanged" object:nil];
        
        [self setupSilentAudioPlayer];
        [self restoreExistingDownloads];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Генерация и настройка Silent Audio Loop

- (void)handleBackgroundAudioSettingChange:(NSNotification *)note
{
    BOOL isEnabled = [note.object boolValue];
    NSLog(@"[HRDownloadManager] Получено уведомление о фоновом аудио: %@", isEnabled ? @"ВКЛЮЧИТЬ" : @"ОТКЛЮЧИТЬ");
    
    if (isEnabled) {
        if (!self.silentAudioPlayer) {
            [self setupSilentAudioPlayer];
            NSLog(@"[HRDownloadManager] SilentAudioPlayer создан.");
        } else {
            NSLog(@"[HRDownloadManager] SilentAudioPlayer уже активен.");
        }
    } else {
        if (self.silentAudioPlayer) {
            [self.silentAudioPlayer stop];
            self.silentAudioPlayer = nil;
            NSLog(@"[HRDownloadManager] SilentAudioPlayer остановлен и освобожден.");
        } else {
            NSLog(@"[HRDownloadManager] SilentAudioPlayer уже был отключен.");
        }
    }
    
    // Настройка действует сразу, даже если загрузка уже идёт
    [self updatePowerAssertionState];
}

- (void)setVideoPlayerVisible:(BOOL)visible
{
    _videoPlayerVisible = visible;
    if (visible) {
        // Звук видео не должен зависеть от переключателя беззвучного режима
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    } else {
        [self releaseAudioSessionIfPossible];
    }
}

- (void)releaseAudioSessionIfPossible
{
    if (!self.audioSessionActivated || self.videoPlayerVisible || self.silentAudioPlayer.isPlaying) return;
    
    [[AVAudioSession sharedInstance] setActive:NO error:nil];
    self.audioSessionActivated = NO;
}

- (void)setupSilentAudioPlayer
{
    BOOL isBgEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"HR_BACKGROUND_AUDIO_ENABLED"];
    if (!isBgEnabled) return;
    
    // Программная генерация 1-секундного тишайшего WAV-файла (PCM, 8000 Hz, 16 bit, Mono)
    NSData *wavData = [self generateSilentWAVData];
    if (!wavData) return;
    
    NSError *error = nil;
    _silentAudioPlayer = [[AVAudioPlayer alloc] initWithData:wavData error:&error];
    if (!_silentAudioPlayer || error) {
        NSLog(@"[HRDownloadManager] Ошибка инициализации фонового плеера тишины: %@", error);
        return;
    }
    
    _silentAudioPlayer.numberOfLoops = -1; // Бесконечный цикл воспроизведения
    _silentAudioPlayer.volume = 0.01f;     // Минимальная громкость для удержания аудио-сессии iOS
    [_silentAudioPlayer prepareToPlay];
}

- (NSData *)generateSilentWAVData
{
    const uint32_t sampleRate = 8000;
    const uint16_t numChannels = 1;
    const uint16_t bitsPerSample = 16;
    const uint32_t numSamples = sampleRate; // 1 секунда звука
    const uint32_t dataSize = numSamples * numChannels * (bitsPerSample / 8);
    const uint32_t chunkSize = 36 + dataSize;
    
    NSMutableData *data = [NSMutableData dataWithCapacity:44 + dataSize];
    
    // RIFF Header
    [data appendBytes:"RIFF" length:4];
    [data appendBytes:&chunkSize length:4];
    [data appendBytes:"WAVE" length:4];
    
    // fmt Subchunk
    [data appendBytes:"fmt " length:4];
    uint32_t subchunk1Size = 16;
    uint16_t audioFormat = 1; // PCM
    uint32_t byteRate = sampleRate * numChannels * (bitsPerSample / 8);
    uint16_t blockAlign = numChannels * (bitsPerSample / 8);
    
    [data appendBytes:&subchunk1Size length:4];
    [data appendBytes:&audioFormat length:2];
    [data appendBytes:&numChannels length:2];
    [data appendBytes:&sampleRate length:4];
    [data appendBytes:&byteRate length:4];
    [data appendBytes:&blockAlign length:2];
    [data appendBytes:&bitsPerSample length:2];
    
    // data Subchunk (заполнен нулями — чистая тишина)
    [data appendBytes:"data" length:4];
    [data appendBytes:&dataSize length:4];
    
    void *zeroBytes = calloc(1, dataSize);
    if (zeroBytes) {
        [data appendBytes:zeroBytes length:dataSize];
        free(zeroBytes);
    }
    
    return data;
}

#pragma mark - Сохранение Состояния (База Метаданных)

- (void)saveMetadataForTask:(HRDownloadTask *)task
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *meta = [[defaults dictionaryForKey:kHRMetadataStoreKey] mutableCopy];
    if (!meta) meta = [[NSMutableDictionary alloc] init];
    
    NSDictionary *taskInfo = @{
                               @"title": task.title ?: @"",
                               @"subtitle": task.subtitle ?: @"",
                               @"totalBytes": @(task.totalBytes),
                               @"status": @(task.status),
                               @"fileName": [task.localFilePath lastPathComponent] ?: @"",
                               @"url": task.remoteURLString ?: @"",
                               @"translatorId": @(task.translatorId),
                               @"quality": task.quality ?: @""
                               };
    [meta setObject:taskInfo forKey:task.taskId];
    
    [defaults setObject:meta forKey:kHRMetadataStoreKey];
    [defaults synchronize];
}

- (void)removeMetadataForTaskId:(NSString *)taskId
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *meta = [[defaults dictionaryForKey:kHRMetadataStoreKey] mutableCopy];
    if (meta && [meta objectForKey:taskId]) {
        [meta removeObjectForKey:taskId];
        [defaults setObject:meta forKey:kHRMetadataStoreKey];
        [defaults synchronize];
    }
}

// Имя файла: "Название - Серия (taskId).mp4", в старых версиях просто "taskId.mp4"
- (NSString *)taskIdFromFileName:(NSString *)fileName
{
    NSString *baseName = [fileName stringByDeletingPathExtension];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\\((\\d+_(?:movie|s\\d+_e\\d+))\\)$" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:baseName options:0 range:NSMakeRange(0, [baseName length])];
    return match ? [baseName substringWithRange:[match rangeAtIndex:1]] : baseName;
}

- (void)fillTask:(HRDownloadTask *)task fromMetadata:(NSDictionary *)taskInfo
{
    task.title = [taskInfo objectForKey:@"title"];
    task.subtitle = [taskInfo objectForKey:@"subtitle"];
    task.totalBytes = [[taskInfo objectForKey:@"totalBytes"] longLongValue];
    task.remoteURLString = [taskInfo objectForKey:@"url"];
    task.translatorId = [[taskInfo objectForKey:@"translatorId"] integerValue];
    task.quality = [taskInfo objectForKey:@"quality"];
}

- (void)restoreExistingDownloads
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *meta = [defaults dictionaryForKey:kHRMetadataStoreKey];
    NSMutableSet *restoredIds = [NSMutableSet set];
    
    NSString *dir = [self downloadsDirectory];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    
    for (NSString *fileName in files) {
        if (![fileName hasSuffix:@".mp4"]) continue;
        
        NSString *fullPath = [dir stringByAppendingPathComponent:fileName];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:fullPath error:nil];
        long long fileSize = [[attrs objectForKey:NSFileSize] longLongValue];
        if (fileSize <= 0) continue;
        
        HRDownloadTask *task = [[HRDownloadTask alloc] init];
        task.taskId = [self taskIdFromFileName:fileName];
        if ([restoredIds containsObject:task.taskId]) {
            // Второй файл с тем же ID показываем отдельной записью
            task.taskId = [fileName stringByDeletingPathExtension];
        }
        task.localFilePath = fullPath;
        task.downloadedBytes = fileSize;
        
        NSDictionary *taskInfo = [meta objectForKey:task.taskId];
        if (taskInfo) {
            [self fillTask:task fromMetadata:taskInfo];
            
            NSInteger savedStatus = [[taskInfo objectForKey:@"status"] integerValue];
            if (task.totalBytes > 0) {
                // Размер известен, поэтому готовность определяем по нему, а не по записанному статусу
                BOOL isComplete = (fileSize >= task.totalBytes);
                task.status = isComplete ? HRDownloadStatusFinished : HRDownloadStatusPaused;
                task.progress = isComplete ? 1.0f : (float)fileSize / (float)task.totalBytes;
            } else if (savedStatus == HRDownloadStatusFinished) {
                task.status = HRDownloadStatusFinished;
                task.progress = 1.0f;
            } else {
                task.status = HRDownloadStatusPaused;
            }
        } else {
            task.title = [fileName stringByDeletingPathExtension];
            task.subtitle = @"Локальный файл";
            task.totalBytes = fileSize;
            task.status = HRDownloadStatusFinished;
            task.progress = 1.0f;
        }
        
        [restoredIds addObject:task.taskId];
        [_internalTasks addObject:task];
    }
    
    // Задачи, которые стояли в очереди и ещё не успели создать файл
    for (NSString *taskId in [[meta allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([restoredIds containsObject:taskId]) continue;
        
        NSDictionary *taskInfo = [meta objectForKey:taskId];
        NSString *fileName = [taskInfo objectForKey:@"fileName"];
        if ([fileName length] == 0 || [[taskInfo objectForKey:@"status"] integerValue] == HRDownloadStatusFinished) continue;
        
        HRDownloadTask *task = [[HRDownloadTask alloc] init];
        task.taskId = taskId;
        task.localFilePath = [dir stringByAppendingPathComponent:fileName];
        [self fillTask:task fromMetadata:taskInfo];
        task.status = HRDownloadStatusPaused;
        [_internalTasks addObject:task];
    }
}

- (NSArray *)tasks
{
    return [self.internalTasks copy];
}

- (HRDownloadIndicatorState)indicatorState
{
    BOOL isDownloading = NO;
    BOOL hasFailed = NO;
    
    for (HRDownloadTask *task in self.internalTasks) {
        if (task.status == HRDownloadStatusDownloading) {
            isDownloading = YES;
        } else if (task.status == HRDownloadStatusFailed) {
            hasFailed = YES;
        }
    }
    
    if (isDownloading) return HRDownloadIndicatorStateDownloading;
    if (hasFailed) return HRDownloadIndicatorStateFailed;
    return HRDownloadIndicatorStateIdle;
}

- (NSString *)downloadsDirectory
{
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return [[paths objectAtIndex:0] stringByAppendingPathComponent:@"Downloads"];
}

- (BOOL)clearAllDownloads
{
    [self.waitingTaskIDs removeAllObjects];
    [self.linkRequests removeAllObjects];
    
    NSArray *connections = [[self.activeConnections allValues] copy];
    [self.activeConnections removeAllObjects];
    for (NSURLConnection *connection in connections) {
        [connection cancel];
    }
    
    NSArray *handles = [[self.fileHandles allValues] copy];
    [self.fileHandles removeAllObjects];
    for (NSFileHandle *handle in handles) {
        @try { [handle closeFile]; } @catch (NSException *exception) {}
    }
    
    [self.internalTasks removeAllObjects];
    [self updatePowerAssertionState];
    
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *directory = [self downloadsDirectory];
    NSArray *files = [fileManager contentsOfDirectoryAtPath:directory error:nil];
    BOOL allDeleted = YES;
    
    for (NSString *file in files) {
        NSString *fullPath = [directory stringByAppendingPathComponent:file];
        if (![fileManager removeItemAtPath:fullPath error:nil]) {
            allDeleted = NO;
        }
    }
    
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kHRMetadataStoreKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:nil];
    return allDeleted;
}

#pragma mark - Удержание питания и Фоновый аудио-режим

- (void)updatePowerAssertionState
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        if (!iokitHandle) {
            iokitHandle = dlopen(NULL, RTLD_NOW);
        }
        if (iokitHandle) {
            pfn_IOPMAssertionCreateWithName = (IOReturn (*)(CFStringRef, IOPMAssertionLevel, CFStringRef, IOPMAssertionID *))dlsym(iokitHandle, "IOPMAssertionCreateWithName");
            pfn_IOPMAssertionRelease = (IOReturn (*)(IOPMAssertionID))dlsym(iokitHandle, "IOPMAssertionRelease");
        }
    });
    
    BOOL hasActive = NO;
    for (HRDownloadTask *task in self.internalTasks) {
        if (task.status == HRDownloadStatusDownloading) {
            hasActive = YES;
            break;
        }
    }
    
    if (hasActive) {
        // 1. Стандартный UIBackgroundTaskIdentifier
        if (self.bgTask == UIBackgroundTaskInvalid) {
            self.bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
                [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
                self.bgTask = UIBackgroundTaskInvalid;
            }];
        }
        
        // 2. IOKit: блокировка засыпания устройства при заблокированном экране
        if (self.powerAssertion == 0 && pfn_IOPMAssertionCreateWithName != NULL) {
            CFStringRef reason = CFSTR("HDRezka Background Video Download");
            IOPMAssertionID newAssertion = 0;
            IOReturn ret = pfn_IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,
                                                           kIOPMAssertionLevelOn,
                                                           reason,
                                                           &newAssertion);
            if (ret == 0) {
                self.powerAssertion = newAssertion;
                NSLog(@"[IOKit] Сон системы заблокирован для фоновой загрузки.");
            }
        }
        
        // 3. Silent Audio: бесконечная работа при свернутом приложении (кнопка Home)
        if (self.silentAudioPlayer && !self.silentAudioPlayer.isPlaying) {
            AVAudioSession *session = [AVAudioSession sharedInstance];
            [session setCategory:AVAudioSessionCategoryPlayback error:nil];
            [session setActive:YES error:nil];
            self.audioSessionActivated = YES;
            
            [self.silentAudioPlayer play];
            NSLog(@"[Background Audio] Бесконечный фоновый аудиоплеер запущен.");
        }
        
    } else {
        // Загрузок нет: освобождаем ресурсы
        if (self.silentAudioPlayer && self.silentAudioPlayer.isPlaying) {
            [self.silentAudioPlayer pause];
            NSLog(@"[Background Audio] Фоновый аудиоплеер остановлен.");
        }
        
        if (self.powerAssertion != 0 && pfn_IOPMAssertionRelease != NULL) {
            pfn_IOPMAssertionRelease(self.powerAssertion);
            self.powerAssertion = 0;
            NSLog(@"[IOKit] Блокировка сна снята.");
        }
        
        if (self.bgTask != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
            self.bgTask = UIBackgroundTaskInvalid;
        }
    }
    
    [self releaseAudioSessionIfPossible];
}

#pragma mark - Логика Очереди (Queue Limit)

- (NSUInteger)busySlotCount
{
    return [self.activeConnections count] + [self.linkRequests count];
}

- (void)processDownloadQueue
{
    while ([self busySlotCount] < kMaxConcurrentDownloads && self.waitingTaskIDs.count > 0) {
        NSString *nextTaskId = [self.waitingTaskIDs objectAtIndex:0];
        [self.waitingTaskIDs removeObjectAtIndex:0];
        
        HRDownloadTask *taskToStart = nil;
        for (HRDownloadTask *t in self.internalTasks) {
            if ([t.taskId isEqualToString:nextTaskId]) {
                taskToStart = t;
                break;
            }
        }
        
        if (taskToStart) {
            [self startDownloadingTask:taskToStart];
        }
    }
}

#pragma mark - Управление задачами

- (void)downloadMovieTitle:(NSString *)title
                  subtitle:(NSString *)subtitle
                 urlString:(NSString *)urlString
                    taskId:(NSString *)taskId
              translatorId:(NSInteger)translatorId
                   quality:(NSString *)quality
{
    if (!urlString || [urlString length] == 0) return;
    
    for (HRDownloadTask *t in self.internalTasks) {
        if ([t.taskId isEqualToString:taskId]) {
            if (t.status == HRDownloadStatusPaused || t.status == HRDownloadStatusFailed) {
                t.remoteURLString = urlString;
                t.title = title;
                t.subtitle = subtitle;
                t.translatorId = translatorId;
                t.quality = quality;
                [self saveMetadataForTask:t];
                [self resumeTask:t];
            }
            return;
        }
    }
    
    HRDownloadTask *task = [[HRDownloadTask alloc] init];
    task.taskId = taskId;
    task.title = title;
    task.subtitle = subtitle;
    task.remoteURLString = urlString;
    task.translatorId = translatorId;
    task.quality = quality;
    
    // Формируем понятное человеческое имя: "Название - Серия (taskId).mp4"
    NSMutableString *rawName = [NSMutableString string];
    if (title && [title length] > 0) {
        [rawName appendString:title];
    }
    if (subtitle && [subtitle length] > 0) {
        if ([rawName length] > 0) [rawName appendString:@" - "];
        [rawName appendString:subtitle];
    }
    if ([rawName length] == 0) {
        [rawName appendString:taskId];
    } else {
        [rawName appendFormat:@" (%@)", taskId];
    }
    
    // Заменяем все запрещенные символы файловой системы на дефис
    NSCharacterSet *invalidChars = [NSCharacterSet characterSetWithCharactersInString:@"/:\\?%*|\"<>"];
    NSArray *components = [rawName componentsSeparatedByCharactersInSet:invalidChars];
    NSString *sanitizedName = [components componentsJoinedByString:@"-"];
    
    // Убираем двойные пробелы/дефисы по краям
    sanitizedName = [sanitizedName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    
    NSString *safeName = [NSString stringWithFormat:@"%@.mp4", sanitizedName];
    task.localFilePath = [[self downloadsDirectory] stringByAppendingPathComponent:safeName];
    
    [self saveMetadataForTask:task];
    [self.internalTasks addObject:task];
    
    if ([self busySlotCount] < kMaxConcurrentDownloads) {
        [self startDownloadingTask:task];
    } else {
        task.status = HRDownloadStatusWaiting;
        [self saveMetadataForTask:task];
        [self.waitingTaskIDs addObject:task.taskId];
        [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
    }
}

- (void)startDownloadingTask:(HRDownloadTask *)task
{
    task.errorText = nil;
    task.status = HRDownloadStatusDownloading;
    
    NSURL *url = nil;
    if ([task.remoteURLString length] > 0) {
        url = [NSURL URLWithString:task.remoteURLString];
        if (!url) {
            url = [NSURL URLWithString:[task.remoteURLString stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]];
        }
    }
    if (!url) {
        [self refreshLinkForTask:task reason:@"Нет ссылки на видео"];
        return;
    }
    
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:task.localFilePath]) {
        [fm createFileAtPath:task.localFilePath contents:nil attributes:nil];
    }
    
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:task.localFilePath];
    if (!handle) {
        [self failTask:task withText:@"Не удалось создать файл"];
        return;
    }
    [handle seekToEndOfFile];
    task.downloadedBytes = (long long)[handle offsetInFile];
    [self.fileHandles setObject:handle forKey:task.taskId];
    
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:60.0];
    [req setValue:kHRPublicUserAgent forHTTPHeaderField:@"User-Agent"];
    
    if (task.downloadedBytes > 0) {
        NSString *rangeVal = [NSString stringWithFormat:@"bytes=%lld-", task.downloadedBytes];
        [req setValue:rangeVal forHTTPHeaderField:@"Range"];
    }
    
    NSURLConnection *conn = [[NSURLConnection alloc] initWithRequest:req delegate:self startImmediately:NO];
    [self.activeConnections setObject:conn forKey:task.taskId];
    [conn scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [conn start];
    
    [self saveMetadataForTask:task];
    [self updatePowerAssertionState];
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
}

- (void)closeConnectionForTask:(HRDownloadTask *)task
{
    NSURLConnection *conn = [self.activeConnections objectForKey:task.taskId];
    if (conn) {
        [conn cancel];
        [self.activeConnections removeObjectForKey:task.taskId];
    }
    
    NSFileHandle *handle = [self.fileHandles objectForKey:task.taskId];
    if (handle) {
        @try { [handle closeFile]; } @catch (NSException *exception) {}
        [self.fileHandles removeObjectForKey:task.taskId];
    }
}

- (void)failTask:(HRDownloadTask *)task withText:(NSString *)text
{
    NSLog(@"[HRDownloadManager] Ошибка загрузки %@: %@", task.taskId, text);
    [self.waitingTaskIDs removeObject:task.taskId];
    [self.linkRequests removeObjectForKey:task.taskId];
    [self closeConnectionForTask:task];
    
    task.status = HRDownloadStatusFailed;
    task.errorText = text;
    [self saveMetadataForTask:task];
    
    [self updatePowerAssertionState];
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
    [self processDownloadQueue];
}

// Файл на сервере другой (сменилось качество или озвучка): докачивать его к старому нельзя
- (void)restartTaskFromZero:(HRDownloadTask *)task
{
    [self closeConnectionForTask:task];
    [[NSFileManager defaultManager] removeItemAtPath:task.localFilePath error:nil];
    task.downloadedBytes = 0;
    task.totalBytes = 0;
    task.progress = 0.0f;
    [self startDownloadingTask:task];
}

#pragma mark - Обновление устаревшей ссылки

- (void)refreshLinkForTask:(HRDownloadTask *)task reason:(NSString *)reason
{
    [self closeConnectionForTask:task];
    
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^(\\d+)_(?:movie|s(\\d+)_e(\\d+))$" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:task.taskId options:0 range:NSMakeRange(0, [task.taskId length])];
    
    if (!match || task.translatorId <= 0) {
        // Загрузка из старой версии: озвучка не записана, ссылку можно получить только из карточки
        [self failTask:task withText:[reason stringByAppendingString:@". Скачайте ещё раз из карточки"]];
        return;
    }
    if (task.linkRefreshAttempted) {
        [self failTask:task withText:reason];
        return;
    }
    task.linkRefreshAttempted = YES;
    task.status = HRDownloadStatusDownloading;
    
    NSString *movieId = [task.taskId substringWithRange:[match rangeAtIndex:1]];
    BOOL isSeries = ([match rangeAtIndex:2].location != NSNotFound);
    NSInteger season = isSeries ? [[task.taskId substringWithRange:[match rangeAtIndex:2]] integerValue] : 0;
    NSInteger episode = isSeries ? [[task.taskId substringWithRange:[match rangeAtIndex:3]] integerValue] : 0;
    
    NSObject *request = [[NSObject alloc] init];
    [self.linkRequests setObject:request forKey:task.taskId];
    [self saveMetadataForTask:task];
    [self updatePowerAssertionState];
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
    
    [HRStreamResolver fetchStreamsForMovieId:movieId
                                translatorId:task.translatorId
                                      season:season
                                     episode:episode
                                    isSeries:isSeries
                                      action:(isSeries ? @"get_stream" : @"get_movie")
                                  completion:^(NSDictionary *streams, NSString *subtitles, NSArray *updatedSeasonsData, NSError *error) {
                                      // Пока ждали ответ, загрузку поставили на паузу или удалили
                                      if ([self.linkRequests objectForKey:task.taskId] != request) return;
                                      [self.linkRequests removeObjectForKey:task.taskId];
                                      
                                      NSString *quality = [HRStreamResolver bestQualityKeyFromStreams:streams preferredQuality:task.quality];
                                      NSString *newURL = quality ? [streams objectForKey:quality] : nil;
                                      if ([newURL length] == 0) {
                                          [self failTask:task withText:@"Не удалось обновить ссылку"];
                                          return;
                                      }
                                      
                                      task.remoteURLString = newURL;
                                      [self startDownloadingTask:task];
                                  }];
}

- (void)pauseTask:(HRDownloadTask *)task
{
    [self.waitingTaskIDs removeObject:task.taskId];
    [self.linkRequests removeObjectForKey:task.taskId];
    [self closeConnectionForTask:task];
    
    task.status = HRDownloadStatusPaused;
    [self saveMetadataForTask:task];
    
    [self updatePowerAssertionState];
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
    
    [self processDownloadQueue];
}

- (void)resumeTask:(HRDownloadTask *)task
{
    if (task.status == HRDownloadStatusDownloading || task.status == HRDownloadStatusWaiting) return;
    
    if (task.totalBytes > 0 && task.downloadedBytes >= task.totalBytes) {
        task.status = HRDownloadStatusFinished;
        task.progress = 1.0f;
        [self saveMetadataForTask:task];
        [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadFinishedNotification object:task];
        return;
    }
    
    task.linkRefreshAttempted = NO;
    
    if ([self busySlotCount] < kMaxConcurrentDownloads) {
        [self startDownloadingTask:task];
    } else {
        if (![self.waitingTaskIDs containsObject:task.taskId]) {
            task.status = HRDownloadStatusWaiting;
            [self saveMetadataForTask:task];
            [self.waitingTaskIDs addObject:task.taskId];
            [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
        }
    }
}

- (void)cancelTask:(HRDownloadTask *)task
{
    [self pauseTask:task];
    
    [[NSFileManager defaultManager] removeItemAtPath:task.localFilePath error:nil];
    [self removeMetadataForTaskId:task.taskId];
    [self.internalTasks removeObject:task];
    [self updatePowerAssertionState];
}

#pragma mark - Массовое управление

- (void)pauseAllTasks
{
    [self.waitingTaskIDs removeAllObjects];
    [self.linkRequests removeAllObjects];
    
    NSArray *keys = [self.activeConnections allKeys];
    for (NSString *tId in keys) {
        NSURLConnection *conn = [self.activeConnections objectForKey:tId];
        [conn cancel];
        
        NSFileHandle *handle = [self.fileHandles objectForKey:tId];
        if (handle) {
            [handle closeFile];
        }
    }
    [self.activeConnections removeAllObjects];
    [self.fileHandles removeAllObjects];
    
    for (HRDownloadTask *task in self.internalTasks) {
        if (task.status == HRDownloadStatusDownloading || task.status == HRDownloadStatusWaiting) {
            task.status = HRDownloadStatusPaused;
            [self saveMetadataForTask:task];
            [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
        }
    }
    
    [self updatePowerAssertionState];
}

- (void)resumeAllTasks
{
    for (HRDownloadTask *task in self.internalTasks) {
        if (task.status == HRDownloadStatusPaused || task.status == HRDownloadStatusFailed) {
            [self resumeTask:task];
        }
    }
}

#pragma mark - NSURLConnectionDataDelegate

- (HRDownloadTask *)taskForConnection:(NSURLConnection *)connection
{
    for (NSString *tId in [self.activeConnections allKeys]) {
        if ([self.activeConnections objectForKey:tId] == connection) {
            for (HRDownloadTask *t in self.internalTasks) {
                if ([t.taskId isEqualToString:tId]) return t;
            }
        }
    }
    return nil;
}

// Полный размер файла из заголовка "Content-Range: bytes 100-199/200" или "bytes */200"
- (long long)totalSizeFromContentRange:(NSHTTPURLResponse *)response
{
    NSString *contentRange = nil;
    NSDictionary *headers = [response allHeaderFields];
    for (NSString *name in headers) {
        if ([name caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) {
            contentRange = [headers objectForKey:name];
            break;
        }
    }
    NSRange slash = [contentRange rangeOfString:@"/"];
    if (!contentRange || slash.location == NSNotFound) return 0;
    return [[contentRange substringFromIndex:slash.location + 1] longLongValue];
}

- (long long)freeDiskSpace
{
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:[self downloadsDirectory] error:nil];
    NSNumber *freeSize = [attrs objectForKey:NSFileSystemFreeSize];
    return freeSize ? [freeSize longLongValue] : LLONG_MAX;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response
{
    HRDownloadTask *task = [self taskForConnection:connection];
    if (!task) return;
    
    NSInteger statusCode = 200;
    long long fullSize = 0;
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        statusCode = [(NSHTTPURLResponse *)response statusCode];
        fullSize = [self totalSizeFromContentRange:(NSHTTPURLResponse *)response];
    }
    
    if (statusCode == 416) {
        long long knownSize = (fullSize > 0) ? fullSize : task.totalBytes;
        if (knownSize > 0 && task.downloadedBytes == knownSize) {
            task.totalBytes = knownSize;
            [connection cancel];
            [self connectionDidFinishLoading:connection];
        } else if (task.downloadedBytes > 0) {
            [self restartTaskFromZero:task];
        } else {
            [self failTask:task withText:@"Сервер отклонил запрос (код 416)"];
        }
        return;
    }
    
    // Страница ошибки вместо видео: в файл её писать нельзя
    NSString *mimeType = [[response MIMEType] lowercaseString];
    BOOL isErrorPage = [mimeType isEqualToString:@"text/html"] || [mimeType isEqualToString:@"application/json"];
    
    if (statusCode == 401 || statusCode == 403 || statusCode == 404 || statusCode == 410 ||
        ((statusCode == 200 || statusCode == 206) && isErrorPage)) {
        [self refreshLinkForTask:task reason:@"Ссылка устарела или недоступна"];
        return;
    }
    if (statusCode != 200 && statusCode != 206) {
        [self failTask:task withText:[NSString stringWithFormat:@"Ошибка сервера (код %ld)", (long)statusCode]];
        return;
    }
    
    long long expected = [response expectedContentLength];
    if (expected < 0) expected = 0;
    
    if (statusCode == 206) {
        if (fullSize <= 0 && expected > 0) fullSize = task.downloadedBytes + expected;
        if (task.downloadedBytes > 0 && task.totalBytes > 0 && fullSize > 0 && fullSize != task.totalBytes) {
            [self restartTaskFromZero:task];
            return;
        }
    } else {
        // Сервер отдаёт файл целиком: начинаем запись сначала
        if (task.downloadedBytes > 0) {
            [[self.fileHandles objectForKey:task.taskId] truncateFileAtOffset:0];
            task.downloadedBytes = 0;
            task.progress = 0.0f;
        }
        fullSize = expected;
    }
    
    if (expected > 0) {
        long long freeSpace = [self freeDiskSpace];
        if (expected > freeSpace) {
            [self failTask:task withText:[NSString stringWithFormat:@"Мало места: нужно %.0f МБ, свободно %.0f МБ",
                                          (double)expected / (1024.0 * 1024.0), (double)freeSpace / (1024.0 * 1024.0)]];
            return;
        }
    }
    
    task.linkRefreshAttempted = NO;
    task.totalBytes = fullSize;
    [self saveMetadataForTask:task];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data
{
    HRDownloadTask *task = [self taskForConnection:connection];
    if (!task) return;
    
    NSFileHandle *handle = [self.fileHandles objectForKey:task.taskId];
    if (!handle) return;
    
    @try {
        [handle writeData:data];
    }
    @catch (NSException *exception) {
        NSLog(@"[HRDownloadManager] Ошибка записи: %@", exception);
        [self failTask:task withText:@"Не удалось записать файл, проверьте свободное место"];
        return;
    }
    
    task.downloadedBytes += [data length];
    if (task.totalBytes > 0) {
        task.progress = (float)task.downloadedBytes / (float)task.totalBytes;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadProgressNotification object:task];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection
{
    HRDownloadTask *task = [self taskForConnection:connection];
    if (!task) return;
    
    if (task.downloadedBytes == 0 || task.downloadedBytes < task.totalBytes) {
        [self failTask:task withText:@"Соединение прервано"];
        return;
    }
    
    [self closeConnectionForTask:task];
    
    task.totalBytes = task.downloadedBytes;
    task.status = HRDownloadStatusFinished;
    task.progress = 1.0f;
    [self saveMetadataForTask:task];
    
    [self updatePowerAssertionState];
    [[NSNotificationCenter defaultCenter] postNotificationName:kHRDownloadFinishedNotification object:task];
    
    [self processDownloadQueue];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error
{
    HRDownloadTask *task = [self taskForConnection:connection];
    if (!task) return;
    
    [self failTask:task withText:[error localizedDescription] ?: @"Соединение прервано"];
}

@end
