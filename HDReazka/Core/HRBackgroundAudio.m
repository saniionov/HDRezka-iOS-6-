#import "HRBackgroundAudio.h"
#import <AVFoundation/AVFoundation.h>

@interface HRBackgroundAudio ()

@property (nonatomic, strong) AVAudioPlayer *silentAudioPlayer;
@property (nonatomic, assign) BOOL audioSessionActivated;

@end

@implementation HRBackgroundAudio

+ (HRBackgroundAudio *)sharedAudio
{
    static HRBackgroundAudio *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[HRBackgroundAudio alloc] init];
    });
    return _instance;
}

- (id)init
{
    self = [super init];
    if (self) {
        [self setupSilentAudioPlayer];
    }
    return self;
}

- (void)setEnabled:(BOOL)isEnabled
{
    if (isEnabled) {
        if (!self.silentAudioPlayer) {
            [self setupSilentAudioPlayer];
            NSLog(@"[HRBackgroundAudio] SilentAudioPlayer создан.");
        } else {
            NSLog(@"[HRBackgroundAudio] SilentAudioPlayer уже активен.");
        }
    } else {
        if (self.silentAudioPlayer) {
            [self.silentAudioPlayer stop];
            self.silentAudioPlayer = nil;
            NSLog(@"[HRBackgroundAudio] SilentAudioPlayer остановлен и освобожден.");
        } else {
            NSLog(@"[HRBackgroundAudio] SilentAudioPlayer уже был отключен.");
        }
    }
}

- (void)play
{
    if (self.silentAudioPlayer && !self.silentAudioPlayer.isPlaying) {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        [session setCategory:AVAudioSessionCategoryPlayback error:nil];
        [session setActive:YES error:nil];
        self.audioSessionActivated = YES;
        
        [self.silentAudioPlayer play];
        NSLog(@"[Background Audio] Бесконечный фоновый аудиоплеер запущен.");
    }
}

- (void)pause
{
    if (self.silentAudioPlayer && self.silentAudioPlayer.isPlaying) {
        [self.silentAudioPlayer pause];
        NSLog(@"[Background Audio] Фоновый аудиоплеер остановлен.");
    }
}

#pragma mark - Аудиосессия

- (void)setVideoPlayerVisible:(BOOL)visible
{
    _videoPlayerVisible = visible;
    if (visible) {
        // Звук видео не должен зависеть от переключателя беззвучного режима
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    } else {
        [self releaseSessionIfPossible];
    }
}

- (void)releaseSessionIfPossible
{
    if (!self.audioSessionActivated || self.videoPlayerVisible || self.silentAudioPlayer.isPlaying) return;
    
    [[AVAudioSession sharedInstance] setActive:NO error:nil];
    self.audioSessionActivated = NO;
}

#pragma mark - Тихий звук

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
        NSLog(@"[HRBackgroundAudio] Ошибка инициализации фонового плеера тишины: %@", error);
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

@end
