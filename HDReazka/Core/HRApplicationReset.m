#import "HRApplicationReset.h"
#import "HRBackgroundAudio.h"
#import "HRDatabase.h"
#import "HRDownloadManager.h"
#import "HRHTTPClient.h"
#import "HRImageCache.h"

@implementation HRApplicationReset

+ (BOOL)performWithErrorMessage:(NSString **)outErrorMessage
{
    HRDatabase *database = [HRDatabase sharedDatabase];
    if (![database closeDatabase]) {
        if (outErrorMessage) {
            *outErrorMessage = @"Не удалось безопасно закрыть базу данных. Повторите попытку после перезапуска приложения.";
        }
        return NO;
    }
    
    if (![[HRDownloadManager sharedManager] clearAllDownloads]) {
        [database setupDatabase];
        if (outErrorMessage) {
            *outErrorMessage = @"Не удалось безопасно очистить загрузки. База данных оставлена без изменений; попробуйте ещё раз.";
        }
        return NO;
    }
    
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docDir = ([paths count] > 0) ? [paths objectAtIndex:0] : nil;
    NSString *dbPath = [docDir stringByAppendingPathComponent:@"hdrezka_storage.sqlite"];
    
    NSError *dbError = nil;
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if ([fileManager fileExistsAtPath:dbPath] &&
        ![fileManager removeItemAtPath:dbPath error:&dbError]) {
        [database setupDatabase];
        if (outErrorMessage) {
            *outErrorMessage = @"Не удалось удалить файл базы данных. Загрузки уже остановлены и очищены; остальные настройки и авторизация сохранены.";
        }
        return NO;
    }
    
    [database setupDatabase];
    
    NSString *appDomain = [[NSBundle mainBundle] bundleIdentifier];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (appDomain) {
        [defaults removePersistentDomainForName:appDomain];
    }
    [defaults synchronize];
    
    // Настройка «Загрузка в фоне» удалена вместе с остальными, тихий плеер тоже больше не нужен
    HRBackgroundAudio *backgroundAudio = [HRBackgroundAudio sharedAudio];
    [backgroundAudio setEnabled:NO];
    [backgroundAudio releaseSessionIfPossible];
    
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    for (NSHTTPCookie *cookie in [storage cookies]) {
        [storage deleteCookie:cookie];
    }
    
    [[HRImageCache sharedCache] clearCache];
    
    HRHTTPClient *client = [HRHTTPClient sharedClient];
    client.authMode = HRAuthModePersonal;
    client.baseURLString = @"https://rezka.fi";
    client.customUserAgent = kHRPublicUserAgent;
    
    return YES;
}

@end
