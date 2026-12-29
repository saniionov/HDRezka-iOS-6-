#import <Foundation/Foundation.h>

// «Тихий» звук, который не даёт iOS остановить загрузки в свёрнутом приложении, и общая аудиосессия с видеоплеером.
// Работает, только если в настройках включена «Загрузка в фоне».
@interface HRBackgroundAudio : NSObject

+ (HRBackgroundAudio *)sharedAudio;

// Плеер на экране: пока он открыт, аудиосессию отключать нельзя, иначе видео потеряет звук
@property (nonatomic, assign) BOOL videoPlayerVisible;

// Настройка «Загрузка в фоне» изменилась
- (void)setEnabled:(BOOL)isEnabled;

- (void)play;
- (void)pause;
- (void)releaseSessionIfPossible;

@end
