#import "HRM3UExporter.h"

// Собственный тип плейлиста, объявлен в Info.plist (UTExportedTypeDeclarations).
// Он наследует и текст, и видео, поэтому в «Открыть в…» попадают и плееры, и iFile, Telegram, редакторы
static NSString * const kHRPlaylistUTI = @"contora.hdrezka.m3u-playlist";

// iFile стоит как системное приложение. iOS 5 начинает передачу ему файла, но не завершает её и не сообщает об ошибке,
// поэтому файл открываем по ссылке ifile://: iFile видит папки всех приложений
static NSString * const kIFileBundleID = @"eu.heinelt.ifile";
static const NSTimeInterval kIFileFallbackDelay = 1.0; // время на обычную передачу

@interface HRM3UExporter ()
@property (nonatomic, strong) UIDocumentInteractionController *documentInteractionController;
@property (nonatomic, copy) void (^errorHandler)(NSString *errorTitle, NSString *errorMessage);
@end

@implementation HRM3UExporter

+ (NSString *)playlistContentForSingleVideoTitle:(NSString *)title
                                       urlString:(NSString *)urlString
{
    if (![urlString isKindOfClass:[NSString class]] || [urlString length] == 0) {
        return nil;
    }
    NSString *safeTitle = ([title isKindOfClass:[NSString class]] && [title length] > 0) ? title : @"Видео";
    return [NSString stringWithFormat:@"#EXTM3U\n#EXTINF:-1,%@\n%@\n", safeTitle, urlString];
}

+ (NSString *)playlistContentForSeasonShowTitle:(NSString *)showTitle
                                    seasonTitle:(NSString *)seasonTitle
                                       episodes:(NSArray *)episodes
{
    if (![episodes isKindOfClass:[NSArray class]] || [episodes count] == 0) {
        return nil;
    }
    
    NSString *safeShow = ([showTitle isKindOfClass:[NSString class]] && [showTitle length] > 0) ? showTitle : @"Видео";
    NSString *safeSeason = ([seasonTitle isKindOfClass:[NSString class]] && [seasonTitle length] > 0) ? seasonTitle : @"Сезон";
    
    NSMutableString *m3u = [NSMutableString stringWithString:@"#EXTM3U\n"];
    NSUInteger validCount = 0;
    
    for (NSDictionary *ep in episodes) {
        NSString *epName = [ep objectForKey:@"title"] ?: @"Серия";
        NSString *epURL = [ep objectForKey:@"url"] ?: @"";
        if ([epURL length] > 0) {
            [m3u appendFormat:@"#EXTINF:-1,%@ - %@ (%@)\n%@\n", safeShow, safeSeason, epName, epURL];
            validCount++;
        }
    }
    
    return (validCount > 0) ? m3u : nil;
}

- (void)presentOpenInMenuWithContent:(NSString *)content
                       suggestedName:(NSString *)suggestedName
                            fromRect:(CGRect)rect
                              inView:(UIView *)view
                        errorHandler:(void (^)(NSString *errorTitle, NSString *errorMessage))errorHandler
{
    if (![content isKindOfClass:[NSString class]] || [content length] == 0) {
        if (errorHandler) {
            errorHandler(@"Ошибка", @"Плейлист пустой — нечего передавать.");
        }
        return;
    }
    
    NSString *safeName = [suggestedName stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    safeName = [safeName stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    if (!safeName || [safeName length] == 0) {
        safeName = @"playlist";
    }
    if (![safeName hasSuffix:@".m3u"]) {
        safeName = [safeName stringByAppendingString:@".m3u"];
    }
    
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:safeName];
    NSError *writeError = nil;
    if (![content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        if (errorHandler) {
            errorHandler(@"Ошибка", @"Не удалось создать файл плейлиста.");
        }
        return;
    }
    
    self.errorHandler = errorHandler;
    NSURL *fileURL = [NSURL fileURLWithPath:path];
    self.documentInteractionController = [UIDocumentInteractionController interactionControllerWithURL:fileURL];
    self.documentInteractionController.delegate = self;
    
    NSString *systemUTI = self.documentInteractionController.UTI;
    self.documentInteractionController.UTI = kHRPlaylistUTI;
    
    // Небольшая центральная область-якорь предотвращает ошибки позиционирования UIPopoverController на iPad
    CGRect anchorRect = CGRectMake(CGRectGetMidX(rect), CGRectGetMidY(rect), 1.0f, 1.0f);
    
    BOOL shown = [self.documentInteractionController presentOpenInMenuFromRect:anchorRect
                                                                        inView:view
                                                                      animated:YES];
    BOOL shownWithSystemUTI = NO;
    if (!shown && [systemUTI length] > 0) {
        // Запасной вариант: тип, который определила сама iOS
        self.documentInteractionController.UTI = systemUTI;
        shown = [self.documentInteractionController presentOpenInMenuFromRect:anchorRect
                                                                       inView:view
                                                                     animated:YES];
        shownWithSystemUTI = shown;
    }
    
    NSLog(@"[HRM3UExporter] iOS %@, системный тип .m3u: %@, меню: %@",
          [[UIDevice currentDevice] systemVersion], systemUTI,
          shown ? (shownWithSystemUTI ? @"показано с системным типом" : @"показано с общим типом") : @"не показано");
    
    if (!shown && errorHandler) {
        errorHandler(@"Нет подходящего приложения",
                     @"iOS не нашла приложение, зарегистрированное для открытия файла M3U. Проверь, поддерживает ли установленный плеер импорт M3U-файлов через меню «Открыть в…». Файл плейлиста создан во временной папке приложения.");
    }
}

#pragma mark - UIDocumentInteractionControllerDelegate

- (void)documentInteractionController:(UIDocumentInteractionController *)controller willBeginSendingToApplication:(NSString *)application
{
    NSLog(@"[HRM3UExporter] Передача начата: %@", application);
    if ([application isEqualToString:kIFileBundleID]) {
        [self performSelector:@selector(openInIFile:) withObject:controller.URL afterDelay:kIFileFallbackDelay];
    }
}

- (void)documentInteractionController:(UIDocumentInteractionController *)controller didEndSendingToApplication:(NSString *)application
{
    NSLog(@"[HRM3UExporter] Передача завершена: %@", application);
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)openInIFile:(NSURL *)fileURL
{
    NSString *path = [[fileURL path] stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSURL *url = [NSURL URLWithString:[@"ifile://" stringByAppendingString:path ?: @""]];
    BOOL opened = [[UIApplication sharedApplication] openURL:url];
    NSLog(@"[HRM3UExporter] iFile не принял файл обычным способом, ссылка ifile://: %@", opened ? @"открыта" : @"не поддерживается");
    
    if (!opened && self.errorHandler) {
        self.errorHandler(@"iFile не принял файл",
                          [NSString stringWithFormat:@"Файл можно найти в iFile вручную:\n%@", [fileURL path]]);
    }
}

@end