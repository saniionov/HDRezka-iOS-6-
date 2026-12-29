#import "HRMovieExportActions.h"
#import "HRMovie.h"
#import "HRMovieSelection.h"
#import "HRStreamResolver.h"
#import "HRDownloadManager.h"
#import "HRM3UExporter.h"

@interface HRMovieExportActions () <UIAlertViewDelegate>

@property (nonatomic, strong) HRMovie *movie;
@property (nonatomic, strong) HRMovieSelection *selection;
@property (nonatomic, strong) HRM3UExporter *m3uExporter;
@property (nonatomic, strong) HRSeasonStreamsRequest *playlistRequest;

// Меню плейлиста, которое откроется после закрытия сообщения о пропущенных сериях
@property (nonatomic, copy) void (^playlistMenuAfterAlert)(void);

@end

@implementation HRMovieExportActions

- (id)initWithMovie:(HRMovie *)movie selection:(HRMovieSelection *)selection
{
    self = [super init];
    if (self) {
        _movie = movie;
        _selection = selection;
        _m3uExporter = [[HRM3UExporter alloc] init];
    }
    return self;
}

- (void)downloadCurrentVideo
{
    NSString *streamURL = [self.selection bestStreamURL];
    if (!streamURL || [streamURL length] == 0) {
        [self showSimpleAlertTitle:@"Ошибка" message:@"Прямая ссылка еще не получена."];
        return;
    }
    
    NSString *taskTitle = self.movie.title ?: @"Видео";
    NSString *subTitle = self.selection.isSeries ? [NSString stringWithFormat:@"Сезон %ld, Серия %ld (%@)", (long)self.selection.season, (long)self.selection.episode, self.selection.quality] : [NSString stringWithFormat:@"Фильм (%@)", self.selection.quality];
    NSString *taskId = self.selection.isSeries ? [NSString stringWithFormat:@"%@_s%ld_e%ld", self.movie.movieId, (long)self.selection.season, (long)self.selection.episode] : [NSString stringWithFormat:@"%@_movie", self.movie.movieId];
    
    [[HRDownloadManager sharedManager] downloadMovieTitle:taskTitle
                                                 subtitle:subTitle
                                                urlString:streamURL
                                                subtitles:self.selection.subtitles
                                                   taskId:taskId
                                             translatorId:self.selection.translatorId
                                                  quality:self.selection.quality];
    
    [self showSimpleAlertTitle:@"Загрузка началась" message:@"Значок загрузок на главной стал зелёным. Загрузка продолжится в фоне."];
}

- (void)shareCurrentVideoM3U
{
    NSString *streamURL = [self.selection bestStreamURL];
    if (![streamURL length]) {
        [self showSimpleAlertTitle:@"Ошибка" message:@"Прямая ссылка на видео еще не получена."];
        return;
    }
    
    NSString *title = self.selection.isSeries ? [NSString stringWithFormat:@"%@ - S%02ldE%02ld", self.movie.title, (long)self.selection.season, (long)self.selection.episode] : (self.movie.title ?: @"Видео");
    NSString *content = [HRM3UExporter playlistContentForSingleVideoTitle:title urlString:streamURL];
    
    __weak typeof(self) weakSelf = self;
    [self.m3uExporter presentOpenInMenuWithContent:content
                                     suggestedName:title
                                          fromRect:[self.delegate anchorRectForPlaylistMenu:self]
                                            inView:[self.delegate viewForPlaylistMenu:self]
                                      errorHandler:^(NSString *errorTitle, NSString *errorMessage) {
                                          [weakSelf showSimpleAlertTitle:errorTitle message:errorMessage];
                                      }];
}

- (void)cancelSeasonPlaylist
{
    if (!self.playlistRequest) return;
    [self.playlistRequest cancel];
    self.playlistRequest = nil;
    [self.delegate exportActions:self setLoading:NO];
}

- (void)shareEntireSeasonM3U
{
    [self cancelSeasonPlaylist];
    [self.delegate exportActions:self setLoading:YES];
    NSArray *episodesList = [self.selection episodesForSelectedSeason];
    // Пока идёт запрос, в карточке могут выбрать другой сезон
    NSInteger season = self.selection.season;
    
    __weak typeof(self) weakSelf = self;
    self.playlistRequest = [HRStreamResolver fetchSeasonEpisodeStreamsForMovieId:self.movie.movieId
                                             translatorId:self.selection.translatorId
                                                   season:season
                                             episodesList:episodesList
                                         preferredQuality:self.selection.quality
                                               completion:^(NSArray *resolvedEpisodes) {
                                                   weakSelf.playlistRequest = nil;
                                                   [weakSelf.delegate exportActions:weakSelf setLoading:NO];
                                                   if (![resolvedEpisodes count]) {
                                                       [weakSelf showSimpleAlertTitle:@"Ошибка" message:@"Не удалось получить ссылки на серии сезона."];
                                                       return;
                                                   }
                                                   
                                                   NSString *missing = [HRStreamResolver missingEpisodesTextForList:episodesList resolvedEpisodes:resolvedEpisodes];
                                                   [weakSelf openPlaylistForSeason:season episodes:resolvedEpisodes missingEpisodes:missing];
                                               }];
}

- (void)openPlaylistForSeason:(NSInteger)season episodes:(NSArray *)episodes missingEpisodes:(NSString *)missing
{
    // Карточка уже не на экране: на iPad показ меню отсюда привёл бы к вылету
    if (![self.delegate viewForPlaylistMenu:self].window) return;
    
    NSString *seasonTitle = [NSString stringWithFormat:@"Сезон %ld", (long)season];
    NSString *m3u = [HRM3UExporter playlistContentForSeasonShowTitle:self.movie.title
                                                         seasonTitle:seasonTitle
                                                            episodes:episodes];
    NSString *fileName = [NSString stringWithFormat:@"%@ - %@", self.movie.title ?: @"Видео", seasonTitle];
    
    if ([missing length] == 0) {
        [self presentSeasonPlaylist:m3u fileName:fileName];
        return;
    }
    
    // Блок удерживает этот объект, пока сообщение на экране: UIAlertView не удерживает своего делегата
    void (^openMenu)(void) = ^{
        [self presentSeasonPlaylist:m3u fileName:fileName];
    };
    self.playlistMenuAfterAlert = openMenu;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Плейлист неполный"
                                                    message:[NSString stringWithFormat:@"Не удалось получить ссылки: %@.", missing]
                                                   delegate:self
                                          cancelButtonTitle:@"OK"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)presentSeasonPlaylist:(NSString *)m3u fileName:(NSString *)fileName
{
    if (![self.delegate viewForPlaylistMenu:self].window) return;
    
    __weak typeof(self) weakSelf = self;
    [self.m3uExporter presentOpenInMenuWithContent:m3u
                                     suggestedName:fileName
                                          fromRect:[self.delegate anchorRectForPlaylistMenu:self]
                                            inView:[self.delegate viewForPlaylistMenu:self]
                                      errorHandler:^(NSString *errorTitle, NSString *errorMessage) {
                                          [weakSelf showSimpleAlertTitle:errorTitle message:errorMessage];
                                      }];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex
{
    void (^openMenu)(void) = self.playlistMenuAfterAlert;
    self.playlistMenuAfterAlert = nil;
    if (openMenu) openMenu();
}

- (void)downloadEntireSeason
{
    [self.delegate exportActions:self setLoading:YES];
    NSArray *episodesList = [self.selection episodesForSelectedSeason];
    // Пока идёт запрос, в карточке могут выбрать другой сезон, озвучку или качество
    NSInteger season = self.selection.season;
    NSInteger translatorId = self.selection.translatorId;
    NSString *quality = self.selection.quality;
    
    [HRStreamResolver fetchSeasonEpisodeStreamsForMovieId:self.movie.movieId
                                             translatorId:translatorId
                                                   season:season
                                             episodesList:episodesList
                                         preferredQuality:quality
                                               completion:^(NSArray *resolvedEpisodes) {
                                                   [self.delegate exportActions:self setLoading:NO];
                                                   if (!resolvedEpisodes || [resolvedEpisodes count] == 0) {
                                                       [self showSimpleAlertTitle:@"Ошибка" message:@"Не удалось получить список серий сезона."];
                                                       return;
                                                   }
                                                   
                                                   for (NSDictionary *ep in resolvedEpisodes) {
                                                       NSString *epName = [ep objectForKey:@"title"];
                                                       NSString *epUrl = [ep objectForKey:@"url"];
                                                       NSNumber *epNum = [ep objectForKey:@"episode"];
                                                       
                                                       NSString *taskId = [NSString stringWithFormat:@"%@_s%ld_e%@", self.movie.movieId, (long)season, epNum];
                                                       NSString *subTitle = [NSString stringWithFormat:@"Сезон %ld, %@", (long)season, epName];
                                                       
                                                       [[HRDownloadManager sharedManager] downloadMovieTitle:self.movie.title
                                                                                                    subtitle:subTitle
                                                                                                   urlString:epUrl
                                                                                                   subtitles:[ep objectForKey:@"subtitles"]
                                                                                                      taskId:taskId
                                                                                                translatorId:translatorId
                                                                                                     quality:quality];
                                                   }
                                                   
                                                   NSString *msg = [NSString stringWithFormat:@"Сезон %ld: в очередь загрузки добавлено серий: %lu", (long)season, (unsigned long)[resolvedEpisodes count]];
                                                   NSString *missing = [HRStreamResolver missingEpisodesTextForList:episodesList resolvedEpisodes:resolvedEpisodes];
                                                   if ([missing length] > 0) {
                                                       msg = [msg stringByAppendingFormat:@"\n\nНе удалось получить ссылки: %@.", missing];
                                                   }
                                                   [self showSimpleAlertTitle:([missing length] > 0 ? @"Сезон добавлен не полностью" : @"Сезон в очереди") message:msg];
                                               }];
}

- (void)showSimpleAlertTitle:(NSString *)title message:(NSString *)msg
{
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:title
                                                    message:msg
                                                   delegate:nil
                                          cancelButtonTitle:@"OK"
                                          otherButtonTitles:nil];
    [alert show];
}

@end
