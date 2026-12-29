#import <Foundation/Foundation.h>

// Субтитры одного видео: какой текст показывать в какую секунду
@interface HRSubtitles : NSObject

// Ссылка на русские субтитры из ответа сайта: "[Русский]https://….vtt,[English]https://….vtt".
// nil, если русских нет
+ (NSURL *)russianURLFromSource:(NSString *)source;

// Загружает (с сайта или с диска) и разбирает файл в фоне. completion вызывается в главном потоке:
// data — сам файл, чтобы его можно было сохранить. При ошибке оба nil
+ (void)loadFromURL:(NSURL *)url completion:(void (^)(HRSubtitles *subtitles, NSData *data))completion;

// Текст файла WebVTT или SRT. nil, если в нём нет ни одной реплики
- (id)initWithText:(NSString *)text;

// nil, если в этот момент никто не говорит
- (NSString *)textAtTime:(NSTimeInterval)time;

@end
