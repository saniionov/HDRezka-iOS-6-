#import "HRMovieDetailViewController.h"
#import "HRStreamResolver.h"
#import "HRMovie.h"
#import "HRMovieSelection.h"
#import "HRImageCache.h"
#import "HRDatabase.h"
#import "HRDownloadManager.h"
#import "HRTheme.h"
#import "HRSelectionSheet.h"
#import "HRMenuGradientCell.h"
#import "HRMovieHeaderView.h"
#import "HRM3UExporter.h"
#import "HRGestureMoviePlayerViewController.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>

#pragma mark - Типизация меню и секций

typedef NS_ENUM(NSInteger, HRActionSheetTag) {
    HRActionSheetTagTranslator = 100,
    HRActionSheetTagSeason = 101,
    HRActionSheetTagEpisode = 102,
    HRActionSheetTagQuality = 103,
    HRActionSheetTagExport = 104
};

typedef NS_ENUM(NSInteger, HRDetailSectionType) {
    HRDetailSectionTranslator = 0,
    HRDetailSectionSeason,
    HRDetailSectionEpisode,
    HRDetailSectionQuality,
    HRDetailSectionPlay,
    HRDetailSectionDownload
};

#pragma mark - Контроллер карточки фильма

@interface HRMovieDetailViewController () <UITableViewDataSource, UITableViewDelegate, UIAlertViewDelegate, HRSelectionSheetDelegate, HRGestureMoviePlayerDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) HRMovieHeaderView *headerView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) HRM3UExporter *m3uExporter;
@property (nonatomic, strong) HRMovieSelection *selection;
@property (nonatomic, assign) NSUInteger streamRequestGeneration;
@property (nonatomic, assign) NSUInteger detailRequestGeneration;

// Серия, которую плеер запросил, но ссылка на неё ещё не пришла
@property (nonatomic, assign) BOOL hasPendingEpisode;
@property (nonatomic, assign) NSInteger pendingSeason;
@property (nonatomic, assign) NSInteger pendingEpisode;

// Меню плейлиста, которое откроется после закрытия сообщения о пропущенных сериях
@property (nonatomic, copy) void (^playlistMenuAfterAlert)(void);

- (void)playCurrentVideoInPlayer;
- (void)downloadCurrentVideo;
- (void)downloadEntireSeason;
- (void)shareCurrentVideoM3U;
- (void)shareEntireSeasonM3U;
- (void)showExportMenu;
- (void)requestVideoStreams;
- (void)updatePadPlayButtonTitle;

@end

@implementation HRMovieDetailViewController

- (id)initWithMovie:(HRMovie *)movie
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _movie = movie;
        _m3uExporter = [[HRM3UExporter alloc] init];
        _selection = [[HRMovieSelection alloc] init];
        _selection.isSeries = movie.isSeries;
        _selection.quality = [[NSUserDefaults standardUserDefaults] stringForKey:@"HR_DEFAULT_QUALITY"] ?: @"720p";
        
        HRMovie *savedMovie = movie.hasSavedSelection ? movie : nil;
        if (!savedMovie) {
            for (HRMovie *histMovie in [[HRDatabase sharedDatabase] allHistory]) {
                if ([histMovie.movieId isEqualToString:movie.movieId]) {
                    savedMovie = histMovie;
                    break;
                }
            }
        }
        
        // Для фильма сезон и серия сбросятся в 0, когда загрузится страница
        _selection.season = MAX(savedMovie.savedSeason, 1);
        _selection.episode = MAX(savedMovie.savedEpisode, 1);
        _selection.translatorId = MAX(savedMovie.savedTranslatorId, 0);
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.movie.title ?: @"Детали";
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:1.0];
    
    self.navigationItem.leftBarButtonItem = [HRTheme createGlossyBackButtonWithTitle:@"Назад"
                                                                              target:self
                                                                              action:@selector(backButtonTapped:)];
    
    self.navigationItem.rightBarButtonItem = [HRTheme createGlossyBarButtonWithTitle:@"Обновить"
                                                                              target:self
                                                                              action:@selector(refreshCardTapped:)];
    
    [self setupHeaderAndTableView];
    
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    self.spinner.center = self.view.center;
    self.spinner.hidesWhenStopped = YES;
    [self.view addSubview:self.spinner];
    
    [self loadMoviePageDetails];
}

- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation duration:(NSTimeInterval)duration
{
    [super willAnimateRotationToInterfaceOrientation:toInterfaceOrientation duration:duration];
    [self setupHeaderAndTableView];
    [self.tableView reloadData];
}

- (void)backButtonTapped:(id)sender
{
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)refreshCardTapped:(id)sender
{
    self.streamRequestGeneration++;
    [self.selection restorePreviousSelection];
    [self.selection clearStreams];
    [self updatePadPlayButtonTitle];
    [self.tableView reloadData];
    [self loadMoviePageDetails];
}

- (void)saveCurrentHistory
{
    NSString *sStr = [NSString stringWithFormat:@"%ld", (long)self.selection.season];
    NSString *eStr = [NSString stringWithFormat:@"%ld", (long)self.selection.episode];
    NSString *tStr = [NSString stringWithFormat:@"%ld", (long)self.selection.translatorId];
    [[HRDatabase sharedDatabase] savePlaybackHistoryForMovie:self.movie season:sStr episode:eStr translatorId:tStr];
}

- (void)setupHeaderAndTableView
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat targetRowHeight = isPad ? 52.0f : 46.0f;
    
    if (!self.tableView) {
        self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
        self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.tableView.dataSource = self;
        self.tableView.delegate = self;
        self.tableView.rowHeight = targetRowHeight;
        self.tableView.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:1.0];
        self.tableView.separatorColor = [UIColor clearColor];
        
        UIView *bgView = [[UIView alloc] initWithFrame:self.tableView.bounds];
        bgView.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:1.0];
        self.tableView.backgroundView = bgView;
        [self.view addSubview:self.tableView];
    } else {
        self.tableView.rowHeight = targetRowHeight;
    }
    
    // Описание уже могло загрузиться: при повороте переносим его в новую шапку
    HRMovieHeaderView *headerView = [[HRMovieHeaderView alloc] initWithWidth:self.view.bounds.size.width
                                                                       title:self.movie.title
                                                             descriptionText:self.headerView.descriptionText];
    self.headerView = headerView;
    
    [headerView.favoriteButton addTarget:self action:@selector(toggleFavorite:) forControlEvents:UIControlEventTouchUpInside];
    [headerView.playButton addTarget:self action:@selector(playCurrentVideoInPlayer) forControlEvents:UIControlEventTouchUpInside];
    [headerView.downloadButton addTarget:self action:@selector(showExportMenu) forControlEvents:UIControlEventTouchUpInside];
    [self updateFavoriteButtonStyle];
    [self updatePadPlayButtonTitle];
    
    if (self.movie.posterURLString && [self.movie.posterURLString length] > 0) {
        [[HRImageCache sharedCache] loadImageForURLString:self.movie.posterURLString completion:^(UIImage *image) {
            if (image) {
                // Пока постер загружался, шапку могли собрать заново
                self.headerView.posterImageView.image = image;
            }
        }];
    }
    
    self.tableView.tableHeaderView = headerView;
}

- (void)updatePadPlayButtonTitle
{
    [self.headerView setStreamReady:([self.selection.streams count] > 0)];
}

- (void)updateFavoriteButtonStyle
{
    [self.headerView setFavorite:[[HRDatabase sharedDatabase] isFavorite:self.movie.movieId]];
}

- (void)toggleFavorite:(UIButton *)sender
{
    BOOL isFav = [[HRDatabase sharedDatabase] isFavorite:self.movie.movieId];
    if (isFav) {
        [[HRDatabase sharedDatabase] removeFavoriteWithMovieId:self.movie.movieId];
    } else {
        NSString *sStr = [NSString stringWithFormat:@"%ld", (long)self.selection.season];
        NSString *eStr = [NSString stringWithFormat:@"%ld", (long)self.selection.episode];
        NSString *tStr = [NSString stringWithFormat:@"%ld", (long)self.selection.translatorId];
        [[HRDatabase sharedDatabase] addFavorite:self.movie season:sStr episode:eStr translatorId:tStr];
    }
    [self updateFavoriteButtonStyle];
}

#pragma mark - Загрузка страницы и потоков

- (void)loadMoviePageDetails
{
    [self.spinner startAnimating];
    self.detailRequestGeneration++;
    NSUInteger detailGeneration = self.detailRequestGeneration;
    
    [HRStreamResolver fetchMoviePageDetails:self.movie
                                 completion:^(NSString *descriptionText,
                                              BOOL isSeries,
                                              NSArray *translators,
                                              NSArray *seasonsData,
                                              NSInteger defaultTranslatorId,
                                              NSError *error) {
                                     if (detailGeneration != self.detailRequestGeneration) return;
                                     [self.spinner stopAnimating];
                                     
                                     if (error) {
                                         [self showSimpleAlertTitle:@"Ошибка" message:error.localizedDescription];
                                         return;
                                     }
                                     
                                     [self.selection applyPageWithSeries:isSeries
                                                              translators:translators
                                                              seasonsData:seasonsData
                                                      defaultTranslatorId:defaultTranslatorId];
                                     [self.headerView showDescriptionText:descriptionText];
                                     
                                     [self updatePadPlayButtonTitle];
                                     
                                     [self.tableView reloadData];
                                     [self requestVideoStreams];
                                 }];
}

- (void)requestVideoStreams
{
    [self.spinner startAnimating];
    
    NSString *action = @"get_movie";
    if (self.selection.isSeries) {
        action = ([self.selection.seasonsData count] == 0) ? @"get_episodes" : @"get_stream";
    }
    
    self.streamRequestGeneration++;
    NSUInteger requestGeneration = self.streamRequestGeneration;
    
    [HRStreamResolver fetchStreamsForMovieId:self.movie.movieId
                                translatorId:self.selection.translatorId
                                      season:self.selection.season
                                     episode:self.selection.episode
                                    isSeries:self.selection.isSeries
                                      action:action
                                  completion:^(NSDictionary *streams, NSString *subtitles, NSArray *updatedSeasonsData, NSError *error) {
                                      if (requestGeneration != self.streamRequestGeneration) return;
                                      [self.spinner stopAnimating];
                                      
                                      if (error) {
                                          [self.selection clearStreams];
                                          [self updatePadPlayButtonTitle];
                                          [self.tableView reloadData];
                                          [self handleStreamFailure:error];
                                          return;
                                      }
                                      
                                      if ([updatedSeasonsData count] > 0) {
                                          [self.selection updateSeasonsData:updatedSeasonsData];
                                      }
                                      
                                      if ([action isEqualToString:@"get_episodes"] && [self.selection.seasonsData count] > 0) {
                                          [self.selection clearStreams];
                                          [self updatePadPlayButtonTitle];
                                          [self.tableView reloadData];
                                          if (self.selection.season > 0 && self.selection.episode > 0) {
                                              [self requestVideoStreams];
                                          }
                                          return;
                                      }
                                      
                                      if (streams && [streams count] > 0) {
                                          // Озвучка рабочая: теперь её можно запомнить
                                          [self.selection confirmWithStreams:streams subtitles:subtitles];
                                          [self saveCurrentHistory];
                                          
                                          [self updatePadPlayButtonTitle];
                                          [self.tableView reloadData];
                                      } else {
                                          [self.selection clearStreams];
                                          [self updatePadPlayButtonTitle];
                                          [self.tableView reloadData];
                                          [self handleStreamFailure:nil];
                                      }
                                  }];
}

#pragma mark - Недоступная озвучка

- (void)handleStreamFailure:(NSError *)error
{
    // Карточку уже закрыли: сообщение на другом экране только запутает
    if (!self.navigationController) return;
    
    NSString *failedName = [self.selection translatorName];
    BOOL isPremium = [self.selection isPremiumTranslator];
    BOOL serverHasNoStreams = (error == nil ||
                               ([error.domain isEqualToString:HRStreamResolverErrorDomain] &&
                                (error.code == HRStreamResolverErrorNoStreams || error.code == HRStreamResolverErrorServerRefused)));
    
    NSString *title = nil;
    NSString *reason = nil;
    if (serverHasNoStreams && isPremium) {
        title = @"Нужен Premium";
        reason = [NSString stringWithFormat:@"Озвучка «%@» доступна только с подпиской Premium на HDRezka.", failedName];
    } else {
        title = @"Видео недоступно";
        reason = [NSString stringWithFormat:@"Не удалось получить видео в озвучке «%@». %@", failedName, error.localizedDescription ?: @"Сервер не вернул ссылки на видео."];
    }
    
    // 1. Озвучку только что выбрали: возвращаем прежнюю вместе с сезонами, серией и ссылками
    if ([self.selection restorePreviousSelection]) {
        [self updatePadPlayButtonTitle];
        [self.tableView reloadData];
        [self showSimpleAlertTitle:title message:[NSString stringWithFormat:@"%@\n\nВозвращена озвучка «%@».", reason, [self.selection translatorName]]];
        if ([self.selection.streams count] == 0) {
            [self requestVideoStreams];
        }
        return;
    }
    
    // 2. Недоступная озвучка пришла из истории: один раз пробуем обычную
    if (serverHasNoStreams && [self.selection fallBackToFreeTranslator]) {
        [self.tableView reloadData];
        [self showSimpleAlertTitle:title message:[NSString stringWithFormat:@"%@\n\nВыбрана озвучка «%@».", reason, [self.selection translatorName]]];
        [self requestVideoStreams];
        return;
    }
    
    [self showSimpleAlertTitle:title message:reason];
}

#pragma mark - Маппинг секций и таблицы

- (HRDetailSectionType)sectionTypeForIndex:(NSInteger)section
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    if (isPad) {
        if (self.selection.isSeries) {
            return (HRDetailSectionType)section;
        } else {
            return (section == 0) ? HRDetailSectionTranslator : HRDetailSectionQuality;
        }
    } else {
        if (self.selection.isSeries) {
            return (HRDetailSectionType)section;
        } else {
            if (section == 0) return HRDetailSectionTranslator;
            if (section == 1) return HRDetailSectionQuality;
            if (section == 2) return HRDetailSectionPlay;
            return HRDetailSectionDownload;
        }
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    if (isPad) {
        return self.selection.isSeries ? 4 : 2;
    } else {
        return self.selection.isSeries ? 6 : 4;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section
{
    return 0.01f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    HRDetailSectionType type = [self sectionTypeForIndex:section];
    
    if (type == HRDetailSectionTranslator || type == HRDetailSectionSeason || type == HRDetailSectionEpisode) {
        return isPad ? 6.0f : 4.0f;
    }
    if (type == HRDetailSectionQuality) {
        return isPad ? 0.01f : 10.0f;
    }
    if (type == HRDetailSectionPlay) {
        return 8.0f;
    }
    return 10.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section
{
    CGFloat h = [self tableView:tableView heightForFooterInSection:section];
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, h)];
    v.backgroundColor = [UIColor clearColor];
    return v;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
    cell.backgroundColor = [UIColor clearColor];
    cell.backgroundView = nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    HRDetailSectionType type = [self sectionTypeForIndex:indexPath.section];
    
    if (type <= HRDetailSectionQuality) {
        static NSString *MenuID = @"HRMenuGradientCellID";
        HRMenuGradientCell *cell = [tableView dequeueReusableCellWithIdentifier:MenuID];
        if (!cell) {
            cell = [[HRMenuGradientCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:MenuID];
        }
        
        switch (type) {
            case HRDetailSectionTranslator:
                cell.customTextLabel.text = @"Озвучка";
                cell.customDetailLabel.text = [self.selection translatorName];
                break;
            case HRDetailSectionSeason:
                cell.customTextLabel.text = @"Сезон";
                cell.customDetailLabel.text = [NSString stringWithFormat:@"Сезон %ld", (long)self.selection.season];
                break;
            case HRDetailSectionEpisode:
                cell.customTextLabel.text = @"Серия";
                cell.customDetailLabel.text = [NSString stringWithFormat:@"Серия %ld", (long)self.selection.episode];
                break;
            case HRDetailSectionQuality:
                cell.customTextLabel.text = @"Качество";
                cell.customDetailLabel.text = self.selection.quality ?: @"720p";
                break;
            default:
                break;
        }
        return cell;
    } else {
        static NSString *ButtonID = @"ButtonCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ButtonID];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:ButtonID];
            cell.backgroundView = [[UIView alloc] initWithFrame:CGRectZero];
            cell.backgroundColor = [UIColor clearColor];
            cell.contentView.backgroundColor = [UIColor clearColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            
            UIView *btnView = [[UIView alloc] initWithFrame:CGRectZero];
            btnView.tag = 777;
            btnView.layer.cornerRadius = 14.0f;
            btnView.layer.masksToBounds = YES;
            
            UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
            iconView.tag = 778;
            iconView.contentMode = UIViewContentModeScaleAspectFit;
            [btnView addSubview:iconView];
            
            UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectZero];
            titleLbl.tag = 779;
            titleLbl.backgroundColor = [UIColor clearColor];
            titleLbl.font = [UIFont boldSystemFontOfSize:14.0f];
            titleLbl.shadowColor = [UIColor clearColor];
            titleLbl.shadowOffset = CGSizeZero;
            [btnView addSubview:titleLbl];
            
            [cell.contentView addSubview:btnView];
        }
        
        UIView *btnView = [cell.contentView viewWithTag:777];
        UIImageView *iconView = (UIImageView *)[btnView viewWithTag:778];
        UILabel *titleLbl = (UILabel *)[btnView viewWithTag:779];
        
        CGFloat tableW = tableView.bounds.size.width;
        CGFloat cellExpectedW = tableW - 20.0f;
        CGFloat btnW = floorf(tableW * 0.70f);
        CGFloat btnH = tableView.rowHeight > 0 ? tableView.rowHeight : 44.0f;
        CGFloat btnX = floorf((cellExpectedW - btnW) / 2.0f);
        
        btnView.frame = CGRectMake(btnX, 0.0f, btnW, btnH);
        
        NSString *btnTitle = (type == HRDetailSectionPlay) ?
        (([self.selection.streams count] > 0) ? @"Смотреть онлайн" : @"Загрузка потока...") :
        @"Скачать / Плейлист M3U";
        
        CGSize titleSize = [btnTitle sizeWithFont:titleLbl.font];
        CGSize iconSize = CGSizeMake(22.0f, 22.0f);
        CGFloat spacing = 8.0f;
        CGFloat contentW = iconSize.width + spacing + ceilf(titleSize.width);
        CGFloat startX = floorf((btnW - contentW) / 2.0f);
        if (startX < 6.0f) startX = 6.0f;
        
        iconView.frame = CGRectMake(startX, floorf((btnH - iconSize.height) / 2.0f), iconSize.width, iconSize.height);
        titleLbl.frame = CGRectMake(startX + iconSize.width + spacing, 0.0f, btnW - startX - iconSize.width - spacing, btnH);
        titleLbl.text = btnTitle;
        
        if (type == HRDetailSectionPlay) {
            btnView.backgroundColor = [UIColor colorWithRed:0.449f green:0.030f blue:0.047f alpha:1.0f];
            titleLbl.textColor = [UIColor whiteColor];
            iconView.image = [HRTheme playIconWithColor:[UIColor whiteColor] size:iconSize];
        } else {
            btnView.backgroundColor = [UIColor colorWithRed:0.150f green:0.150f blue:0.161f alpha:1.0f];
            titleLbl.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
            iconView.image = [HRTheme downloadIconWithColor:[UIColor colorWithWhite:0.92f alpha:1.0f] size:iconSize];
        }
        
        return cell;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    HRDetailSectionType type = [self sectionTypeForIndex:indexPath.section];
    switch (type) {
        case HRDetailSectionTranslator:
            [self showTranslatorSelector];
            break;
        case HRDetailSectionSeason:
            [self showSeasonSelector];
            break;
        case HRDetailSectionEpisode:
            [self showEpisodeSelector];
            break;
        case HRDetailSectionQuality:
            [self showQualitySelector];
            break;
        case HRDetailSectionPlay:
            [self playCurrentVideoInPlayer];
            break;
        case HRDetailSectionDownload:
            [self showExportMenu];
            break;
    }
}

#pragma mark - Вызовы списков выбора

- (void)showSelectionSheetWithTitle:(NSString *)title items:(NSArray *)items tag:(NSInteger)tag
{
    HRSelectionSheet *sheet = [[HRSelectionSheet alloc] initWithTitle:title items:items delegate:self tag:tag];
    UIView *targetView = self.tabBarController.view ?: (self.navigationController.view ?: self.view);
    [sheet showInView:targetView];
}

- (void)showTranslatorSelector
{
    if ([self.selection.translators count] == 0) return;
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *t in self.selection.translators) {
        NSString *name = [t objectForKey:@"name"];
        if ([[t objectForKey:@"premium"] boolValue]) {
            name = [name stringByAppendingString:@" — Premium"];
        }
        [names addObject:name];
    }
    [self showSelectionSheetWithTitle:@"Озвучка" items:names tag:HRActionSheetTagTranslator];
}

- (void)showSeasonSelector
{
    if ([self.selection.seasonsData count] == 0) return;
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *s in self.selection.seasonsData) {
        [names addObject:[s objectForKey:@"title"]];
    }
    [self showSelectionSheetWithTitle:@"Сезон" items:names tag:HRActionSheetTagSeason];
}

- (void)showEpisodeSelector
{
    NSArray *eps = [self.selection episodesForSelectedSeason];
    if ([eps count] == 0) return;
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *ep in eps) {
        [names addObject:[ep objectForKey:@"name"]];
    }
    [self showSelectionSheetWithTitle:@"Серия" items:names tag:HRActionSheetTagEpisode];
}

- (void)showQualitySelector
{
    NSArray *qualities = [self.selection availableQualities];
    if ([qualities count] == 0) return;
    [self showSelectionSheetWithTitle:@"Качество" items:qualities tag:HRActionSheetTagQuality];
}

- (void)showExportMenu
{
    NSArray *exportItems = nil;
    NSString *menuTitle = nil;
    
    if (self.selection.isSeries && [self.selection.seasonsData count] > 0) {
        menuTitle = @"Действия с видео и плейлистами";
        exportItems = @[
                        @"Скачать текущую серию",
                        @"Скачать весь сезон",
                        @"Открыть плейлист серии в…",
                        @"Открыть плейлист сезона в…"
                        ];
    } else {
        menuTitle = @"Действия с фильмом";
        exportItems = @[
                        @"Скачать фильм",
                        @"Открыть плейлист в…"
                        ];
    }
    [self showSelectionSheetWithTitle:menuTitle items:exportItems tag:HRActionSheetTagExport];
}

#pragma mark - HRSelectionSheetDelegate

- (void)selectionSheet:(HRSelectionSheet *)sheet didSelectIndex:(NSInteger)index withTag:(NSInteger)tag
{
    if (tag == HRActionSheetTagTranslator || tag == HRActionSheetTagSeason || tag == HRActionSheetTagEpisode) {
        BOOL changed = NO;
        if (tag == HRActionSheetTagTranslator) changed = [self.selection selectTranslatorAtIndex:index];
        if (tag == HRActionSheetTagSeason) changed = [self.selection selectSeasonAtIndex:index];
        if (tag == HRActionSheetTagEpisode) changed = [self.selection selectEpisodeAtIndex:index];
        if (!changed) return;
        
        [self updatePadPlayButtonTitle];
        [self.tableView reloadData];
        [self requestVideoStreams];
    }
    else if (tag == HRActionSheetTagQuality) {
        NSArray *qualities = [self.selection availableQualities];
        if (index >= 0 && index < [qualities count]) {
            self.selection.quality = [qualities objectAtIndex:index];
            [self.tableView reloadData];
        }
    }
    else if (tag == HRActionSheetTagExport) {
        if (self.selection.isSeries && [self.selection.seasonsData count] > 0) {
            switch (index) {
                case 0: [self downloadCurrentVideo]; break;
                case 1: [self downloadEntireSeason]; break;
                case 2: [self shareCurrentVideoM3U]; break;
                case 3: [self shareEntireSeasonM3U]; break;
                default: break;
            }
        } else {
            switch (index) {
                case 0: [self downloadCurrentVideo]; break;
                case 1: [self shareCurrentVideoM3U]; break;
                default: break;
            }
        }
    }
}

#pragma mark - Воспроизведение, Загрузка и M3U

- (void)playCurrentVideoInPlayer
{
    NSString *streamURL = [self.selection bestStreamURL];
    if (!streamURL || [streamURL length] == 0) {
        [self requestVideoStreams];
        [self showSimpleAlertTitle:@"Подождите" message:@"Запрашиваем прямую ссылку у сервера..."];
        return;
    }
    
    if (self.hasPendingEpisode) {
        // Ответ для прошлого, уже закрытого плеера больше не нужен
        self.hasPendingEpisode = NO;
        self.streamRequestGeneration++;
    }
    
    [self saveCurrentHistory];
    
    // Безопасное экранирование пробелов и кириллицы для iOS 6
    NSString *cleanURL = [streamURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    cleanURL = [cleanURL stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    
    NSURL *videoURL = [NSURL URLWithString:cleanURL];
    if (!videoURL) {
        [self showSimpleAlertTitle:@"Ошибка" message:@"Прямая ссылка имеет неверный формат."];
        return;
    }
    
    HRGestureMoviePlayerViewController *playerVC = [[HRGestureMoviePlayerViewController alloc] initWithContentURL:videoURL];
    playerVC.movieTitle = self.selection.isSeries ?
    [NSString stringWithFormat:@"%@ — S%02ldE%02ld", self.movie.title, (long)self.selection.season, (long)self.selection.episode] :
    (self.movie.title ?: @"Видео");
    playerVC.delegate = self;
    
    [playerVC.moviePlayer prepareToPlay];
    [self presentViewController:playerVC animated:YES completion:nil];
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
                                                   taskId:taskId
                                             translatorId:self.selection.translatorId
                                                  quality:self.selection.quality];
    
    [self showSimpleAlertTitle:@"Загрузка началась" message:@"Значок загрузок на главной стал зелёным. Загрузка продолжится в фоне."];
}

// Меню показываем из основного view, а на iPad направляем на кнопку «Скачать / Плейлист»
- (CGRect)playlistMenuAnchorRect
{
    UIButton *downloadButton = self.headerView.downloadButton;
    if (downloadButton.superview) {
        return [self.view convertRect:downloadButton.bounds fromView:downloadButton];
    }
    return self.view.bounds;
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
                                          fromRect:[self playlistMenuAnchorRect]
                                            inView:self.view
                                      errorHandler:^(NSString *errorTitle, NSString *errorMessage) {
                                          [weakSelf showSimpleAlertTitle:errorTitle message:errorMessage];
                                      }];
}

- (void)shareEntireSeasonM3U
{
    [self.spinner startAnimating];
    NSArray *episodesList = [self.selection episodesForSelectedSeason];
    // Пока идёт запрос, в карточке могут выбрать другой сезон
    NSInteger season = self.selection.season;
    
    __weak typeof(self) weakSelf = self;
    [HRStreamResolver fetchSeasonEpisodeStreamsForMovieId:self.movie.movieId
                                             translatorId:self.selection.translatorId
                                                   season:season
                                             episodesList:episodesList
                                         preferredQuality:self.selection.quality
                                               completion:^(NSArray *resolvedEpisodes) {
                                                   [weakSelf.spinner stopAnimating];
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
    if (![self isViewLoaded] || !self.view.window) return;
    
    NSString *seasonTitle = [NSString stringWithFormat:@"Сезон %ld", (long)season];
    NSString *m3u = [HRM3UExporter playlistContentForSeasonShowTitle:self.movie.title
                                                         seasonTitle:seasonTitle
                                                            episodes:episodes];
    NSString *fileName = [NSString stringWithFormat:@"%@ - %@", self.movie.title ?: @"Видео", seasonTitle];
    
    if ([missing length] == 0) {
        [self presentSeasonPlaylist:m3u fileName:fileName];
        return;
    }
    
    // Блок удерживает карточку, пока сообщение на экране: UIAlertView не удерживает своего делегата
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
    if (![self isViewLoaded] || !self.view.window) return;
    
    __weak typeof(self) weakSelf = self;
    [self.m3uExporter presentOpenInMenuWithContent:m3u
                                     suggestedName:fileName
                                          fromRect:[self playlistMenuAnchorRect]
                                            inView:self.view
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
    [self.spinner startAnimating];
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
                                                   [self.spinner stopAnimating];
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

#pragma mark - HRGestureMoviePlayerDelegate

- (BOOL)moviePlayerDidRequestNextTrack:(HRGestureMoviePlayerViewController *)player
{
    return [self switchToEpisodeOffset:1 inPlayer:player];
}

- (BOOL)moviePlayerDidRequestPreviousTrack:(HRGestureMoviePlayerViewController *)player
{
    return [self switchToEpisodeOffset:-1 inPlayer:player];
}

- (BOOL)switchToEpisodeOffset:(NSInteger)offset inPlayer:(HRGestureMoviePlayerViewController *)player
{
    // При быстрых нажатиях считаем от серии, которая уже загружается
    NSInteger season = self.hasPendingEpisode ? self.pendingSeason : self.selection.season;
    NSInteger episode = self.hasPendingEpisode ? self.pendingEpisode : self.selection.episode;
    
    if (![self.selection findEpisodeWithOffset:offset fromSeason:season episode:episode targetSeason:&season targetEpisode:&episode]) return NO;
    
    [self loadSeason:season episode:episode inPlayer:player];
    return YES;
}

- (void)loadSeason:(NSInteger)season episode:(NSInteger)episode inPlayer:(HRGestureMoviePlayerViewController *)player
{
    // Выбор в карточке и история меняются только после получения ссылки
    self.hasPendingEpisode = YES;
    self.pendingSeason = season;
    self.pendingEpisode = episode;
    
    self.streamRequestGeneration++;
    NSUInteger requestGeneration = self.streamRequestGeneration;
    
    [self.spinner stopAnimating];
    [player showLoadingIndicator];
    
    __weak typeof(self) weakSelf = self;
    [HRStreamResolver fetchStreamsForMovieId:self.movie.movieId
                                translatorId:self.selection.translatorId
                                      season:season
                                     episode:episode
                                    isSeries:YES
                                      action:@"get_stream"
                                  completion:^(NSDictionary *streams, NSString *subtitles, NSArray *updatedSeasonsData, NSError *error) {
                                      HRMovieDetailViewController *strongSelf = weakSelf;
                                      // Уже запрошена другая серия: её ответ придёт отдельно
                                      if (!strongSelf || requestGeneration != strongSelf.streamRequestGeneration) return;
                                      strongSelf.hasPendingEpisode = NO;
                                      
                                      // Плеер закрыли, не дождавшись ответа
                                      if (!player.presentingViewController) return;
                                      
                                      NSString *quality = [HRStreamResolver bestQualityKeyFromStreams:streams preferredQuality:strongSelf.selection.quality];
                                      NSString *cleanURL = quality ? [streams objectForKey:quality] : nil;
                                      cleanURL = [cleanURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                      cleanURL = [cleanURL stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
                                      NSURL *url = ([cleanURL length] > 0) ? [NSURL URLWithString:cleanURL] : nil;
                                      
                                      if (!url) {
                                          [player hideLoadingIndicator];
                                          NSString *message = [NSString stringWithFormat:@"Сезон %ld, серия %ld. %@", (long)season, (long)episode,
                                                               error.localizedDescription ?: @"Сервер не вернул ссылки на видео."];
                                          [strongSelf showSimpleAlertTitle:@"Серия недоступна" message:message];
                                          return;
                                      }
                                      
                                      strongSelf.selection.season = season;
                                      strongSelf.selection.episode = episode;
                                      strongSelf.selection.quality = quality;
                                      strongSelf.selection.streams = streams;
                                      strongSelf.selection.subtitles = subtitles;
                                      [strongSelf saveCurrentHistory];
                                      [strongSelf updatePadPlayButtonTitle];
                                      [strongSelf.tableView reloadData];
                                      
                                      NSString *title = [NSString stringWithFormat:@"%@ — S%02ldE%02ld", strongSelf.movie.title, (long)season, (long)episode];
                                      [player playNewVideoWithURL:url title:title];
                                  }];
}

@end
