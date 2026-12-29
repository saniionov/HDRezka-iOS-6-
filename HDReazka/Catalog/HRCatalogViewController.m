#import "HRCatalogViewController.h"
#import "HRCatalogParser.h"
#import "HRHTTPClient.h"
#import "HRMovie.h"
#import "HRMovieCell.h"
#import "HRMovieDetailViewController.h"
#import "HRDownloadsViewController.h"
#import "HRDownloadManager.h"
#import "HRDownloadTask.h"
#import "HRTheme.h"
#import <QuartzCore/QuartzCore.h>

typedef enum {
    HRCatalogCategoryPopular = 0,
    HRCatalogCategoryFilms = 1,
    HRCatalogCategorySeries = 2
} HRCatalogCategory;

// Следующая страница запрашивается, когда до конца списка осталось столько строк
static const NSInteger kRowsBeforeNextPage = 8;

@interface HRCatalogViewController ()
@property (nonatomic, assign) BOOL isSearching;
@property (nonatomic, assign) HRDownloadIndicatorState lastKnownDownloadState;

@property (nonatomic, assign) HRCatalogCategory currentCategory;
@property (nonatomic, strong) UIButton *popularButton;
@property (nonatomic, strong) UIButton *filmsButton;
@property (nonatomic, strong) UIButton *seriesButton;
@property (nonatomic, strong) UIButton *downloadNavButton;

// Поиск и категории. Лежат поверх списка: уезжают вместе с ним вверх и возвращаются при прокрутке вниз
@property (nonatomic, strong) UIView *headerContainer;
@property (nonatomic, strong) UIView *headerSpacer; // пустое место под них в начале списка
@property (nonatomic, assign) CGFloat lastScrollOffset;
@property (nonatomic, strong) UIView *categoriesBar;

@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, copy) NSString *loadedPath;
@property (nonatomic, assign) NSUInteger loadGeneration;
// Идущая загрузка списка. Вход в аккаунт сюда не попадает: его не отменяем
@property (nonatomic, strong) HRHTTPRequest *catalogRequest;

// Следующая страница открытого списка (loadedPath). 0, если страниц больше нет
@property (nonatomic, assign) NSInteger nextPage;
@property (nonatomic, assign) BOOL nextPageFailed; // после ошибки ждём нажатия, а не повторяем сами
@property (nonatomic, strong) HRHTTPRequest *nextPageRequest;
@property (nonatomic, strong) UIButton *nextPageFooter;
@property (nonatomic, strong) UIActivityIndicatorView *nextPageIndicator;

- (UIButton *)createCategoryButtonWithTitle:(NSString *)title cornerRadius:(CGFloat)cornerRadius tag:(NSInteger)tag;
- (void)layoutGlossLayerForButton:(UIButton *)btn;
- (void)updateCategoryButtonsStyle;
@end

@implementation HRCatalogViewController

- (void)dealloc
{
    // Прокрутка может ещё идти, а делегата таблица не удерживает
    _tableView.delegate = nil;
    _tableView.dataSource = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Кнопка и индикатор загрузок

- (void)setupDownloadNavButton
{
    self.downloadNavButton = [HRTheme createDownloadNavButtonWithTarget:self
                                                                 action:@selector(downloadsButtonTapped)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.downloadNavButton];
    [self forceRefreshDownloadButtonColor];
}

- (void)forceRefreshDownloadButtonColor
{
    dispatch_async(dispatch_get_main_queue(), ^{
        HRDownloadIndicatorState currentState = [HRDownloadManager sharedManager].indicatorState;
        self.lastKnownDownloadState = currentState;
        
        UIColor *targetColor = nil;
        if (currentState == HRDownloadIndicatorStateDownloading) {
            targetColor = [UIColor colorWithRed:0.20f green:0.88f blue:0.30f alpha:1.0f];
        } else if (currentState == HRDownloadIndicatorStateFailed) {
            targetColor = [UIColor colorWithRed:0.95f green:0.15f blue:0.15f alpha:1.0f];
        } else {
            targetColor = [UIColor colorWithWhite:0.65f alpha:1.0f];
        }
        
        UIImage *coloredIcon = [HRTheme createDownloadBarButtonIconWithColor:targetColor];
        [self.downloadNavButton setImage:coloredIcon forState:UIControlStateNormal];
        
        self.downloadNavButton.layer.borderWidth = 0.0f;
        self.downloadNavButton.layer.borderColor = [UIColor clearColor].CGColor;
    });
}

- (void)updateDownloadButtonIndicatorIfNeeded
{
    HRDownloadIndicatorState currentState = [HRDownloadManager sharedManager].indicatorState;
    if (currentState != self.lastKnownDownloadState) {
        [self forceRefreshDownloadButtonColor];
    }
}

#pragma mark - Lifecycle

- (void)viewDidLoad
{
    [super viewDidLoad];
    
    self.title = @"HDRezka";
    self.navigationItem.titleView = [HRTheme createLogoTitleView];
    self.view.backgroundColor = [UIColor blackColor];
    
    [self setupDownloadNavButton];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateDownloadButtonIndicatorIfNeeded)
                                                 name:kHRDownloadProgressNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(forceRefreshDownloadButtonColor)
                                                 name:kHRDownloadFinishedNotification
                                               object:nil];
    
    self.movies = [NSMutableArray array];
    self.currentCategory = HRCatalogCategoryPopular;
    
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat searchH = isPad ? 58.0f : 50.0f;
    CGFloat catH = isPad ? 56.0f : 48.0f;
    CGFloat headerH = searchH + catH;
    CGFloat screenW = self.view.bounds.size.width;
    
    // Монолитная темная шапка
    self.headerContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screenW, headerH)];
    self.headerContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.headerContainer.backgroundColor = [UIColor colorWithRed:0.10f green:0.10f blue:0.11f alpha:1.0f];
    
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, screenW, searchH)];
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"Поиск фильмов и сериалов";
    self.searchBar.barStyle = UIBarStyleBlackOpaque;
    self.searchBar.backgroundColor = [UIColor clearColor];
    
    [self applyCleanSearchBarStyle];
    [self.headerContainer addSubview:self.searchBar];
    
    // Блок кнопок категорий
    self.categoriesBar = [[UIView alloc] initWithFrame:CGRectMake(0, searchH, screenW, catH)];
    self.categoriesBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.categoriesBar.backgroundColor = [UIColor clearColor];
    
    CGFloat btnCornerR = isPad ? 11.0f : 8.0f;
    self.popularButton = [self createCategoryButtonWithTitle:@"Популярное" cornerRadius:btnCornerR tag:0];
    self.filmsButton = [self createCategoryButtonWithTitle:@"Фильмы" cornerRadius:btnCornerR tag:1];
    self.seriesButton = [self createCategoryButtonWithTitle:@"Сериалы" cornerRadius:btnCornerR tag:2];
    
    [self.categoriesBar addSubview:self.popularButton];
    [self.categoriesBar addSubview:self.filmsButton];
    [self.categoriesBar addSubview:self.seriesButton];
    [self.headerContainer addSubview:self.categoriesBar];
    
    [self updateCategoryButtonsStyle];
    
    // Таблица каталога
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.rowHeight = isPad ? 150.0f : 96.0f;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.headerSpacer = [[UIView alloc] initWithFrame:self.headerContainer.bounds];
    self.headerSpacer.backgroundColor = [UIColor clearColor];
    self.tableView.tableHeaderView = self.headerSpacer;
    self.tableView.backgroundColor = [UIColor colorWithRed:0.07 green:0.07 blue:0.07 alpha:1.0];
    // Серая линия вместо красной
    self.tableView.separatorColor = [UIColor colorWithWhite:0.25f alpha:1.0f];
    [self.view addSubview:self.tableView];
    [self.view addSubview:self.headerContainer];
    
    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.loadingIndicator.center = self.view.center;
    self.loadingIndicator.hidesWhenStopped = YES;
    [self.view addSubview:self.loadingIndicator];
    
    // Сообщение вместо пустого списка: ошибка загрузки или пустой поиск
    self.messageLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.messageLabel.backgroundColor = [UIColor clearColor];
    self.messageLabel.textColor = [UIColor colorWithWhite:0.60f alpha:1.0f];
    self.messageLabel.font = [UIFont systemFontOfSize:isPad ? 18.0f : 14.0f];
    self.messageLabel.textAlignment = NSTextAlignmentCenter;
    self.messageLabel.numberOfLines = 0;
    self.messageLabel.hidden = YES;
    [self.view addSubview:self.messageLabel];
    
    self.navigationItem.rightBarButtonItem = [HRTheme createGlossyBarButtonWithTitle:@"Обновить"
                                                                              target:self
                                                                              action:@selector(startLoadingProcess)];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(startLoadingProcess)
                                                 name:@"HRNeedReloadCatalogNotification"
                                               object:nil];
    
    [self startLoadingProcess];
}

- (void)applyCleanSearchBarStyle
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat cornerR = isPad ? 8.0f : 6.0f;
    
    for (UIView *subview in self.searchBar.subviews) {
        if ([subview isKindOfClass:NSClassFromString(@"UISearchBarBackground")]) {
            subview.alpha = 0.0f;
        }
        if ([subview isKindOfClass:[UITextField class]]) {
            UITextField *searchField = (UITextField *)subview;
            searchField.background = nil;
            searchField.disabledBackground = nil;
            searchField.borderStyle = UITextBorderStyleNone;
            searchField.textColor = [UIColor whiteColor];
            searchField.font = [UIFont systemFontOfSize:isPad ? 16.0f : 14.0f];
            
            searchField.backgroundColor = [UIColor colorWithRed:0.153f green:0.153f blue:0.162f alpha:1.0f];
            
            searchField.layer.borderWidth = 0.0f;
            searchField.layer.borderColor = [UIColor clearColor].CGColor;
            searchField.layer.cornerRadius = cornerR;
            searchField.layer.masksToBounds = YES;
            
            [searchField setValue:[UIColor colorWithWhite:0.65f alpha:1.0f] forKeyPath:@"_placeholderLabel.textColor"];
        }
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self forceRefreshDownloadButtonColor];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
    // Открытие карточки прервало загрузку страницы, а список мог остаться прокрученным до конца
    NSIndexPath *lastVisible = [[self.tableView indexPathsForVisibleRows] lastObject];
    if (lastVisible) [self loadNextPageIfNeededForRow:lastVisible.row];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    
    CGFloat screenW = self.view.bounds.size.width;
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    
    CGFloat searchH = isPad ? 58.0f : 50.0f;
    CGFloat padOffset = isPad ? 20.0f : 10.0f;
    CGFloat spacing = isPad ? 10.0f : 7.0f;
    CGFloat btnH = isPad ? 38.0f : 32.0f;
    CGFloat posterTopInCell = isPad ? 12.0f : 8.0f;
    
    CGFloat visibleSearchBottom = 0.0f;
    for (UIView *subview in self.searchBar.subviews) {
        if ([subview isKindOfClass:[UITextField class]]) {
            visibleSearchBottom = CGRectGetMaxY(subview.frame);
            break;
        }
    }
    if (visibleSearchBottom <= 0.0f) {
        visibleSearchBottom = isPad ? 44.0f : 39.0f;
    }
    
    CGFloat searchBarBottomSpace = searchH - visibleSearchBottom;
    CGFloat bottomExtraGap = 8.0f;
    CGFloat catH = searchBarBottomSpace + posterTopInCell + btnH + bottomExtraGap;
    CGFloat totalH = searchH + catH;
    
    if (self.headerContainer) {
        self.headerContainer.frame = CGRectMake(0, self.headerContainer.frame.origin.y, screenW, totalH);
        self.headerSpacer.frame = CGRectMake(0, 0, screenW, totalH);
        self.searchBar.frame = CGRectMake(0, 0, screenW, searchH);
        self.categoriesBar.frame = CGRectMake(0, searchH, screenW, catH);
        self.tableView.tableHeaderView = self.headerSpacer;
    }
    
    CGFloat btnY = floorf((searchBarBottomSpace + posterTopInCell) / 2.0f);
    
    CGFloat totalAvailableW = screenW - (padOffset * 2.0f);
    CGFloat btnW = floorf((totalAvailableW - (spacing * 2.0f)) / 3.0f);
    
    CGFloat x0 = floorf(padOffset);
    CGFloat x1 = floorf(padOffset + btnW + spacing);
    CGFloat x2 = floorf(screenW - padOffset - btnW);
    
    self.popularButton.frame = CGRectIntegral(CGRectMake(x0, btnY, btnW, btnH));
    self.filmsButton.frame = CGRectIntegral(CGRectMake(x1, btnY, btnW, btnH));
    self.seriesButton.frame = CGRectIntegral(CGRectMake(x2, btnY, btnW, btnH));
    
    [self layoutGlossLayerForButton:self.popularButton];
    [self layoutGlossLayerForButton:self.filmsButton];
    [self layoutGlossLayerForButton:self.seriesButton];
    
    self.loadingIndicator.center = CGPointMake(screenW / 2.0f, self.view.bounds.size.height / 2.0f);
    
    CGFloat messageW = MIN(screenW - 40.0f, 520.0f);
    self.messageLabel.frame = CGRectIntegral(CGRectMake((screenW - messageW) / 2.0f, totalH + 10.0f, messageW, 170.0f));
}

- (void)layoutGlossLayerForButton:(UIButton *)btn
{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat h = btn.bounds.size.height;
    CGFloat w = btn.bounds.size.width;
    
    for (CALayer *layer in btn.layer.sublayers) {
        if ([layer.name isEqualToString:@"CategorySubtleGloss"]) {
            layer.frame = CGRectMake(0.0f, 0.0f, w, h);
            break;
        }
    }
    [CATransaction commit];
}

- (void)downloadsButtonTapped
{
    [self.searchBar resignFirstResponder];
    HRDownloadsViewController *downloadsVC = [[HRDownloadsViewController alloc] init];
    [self.navigationController pushViewController:downloadsVC animated:YES];
}

- (UIButton *)createCategoryButtonWithTitle:(NSString *)title cornerRadius:(CGFloat)cornerRadius tag:(NSInteger)tag
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = tag;
    
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:isPad ? 15.5f : 13.5f];
    [btn setTitle:title forState:UIControlStateNormal];
    
    [btn setTitleShadowColor:[UIColor blackColor] forState:UIControlStateNormal];
    btn.titleLabel.shadowOffset = CGSizeMake(0.0f, -1.0f);
    
    CGFloat screenScale = [UIScreen mainScreen].scale;
    btn.titleLabel.layer.contentsScale = screenScale;
    btn.titleLabel.layer.rasterizationScale = screenScale;
    
    btn.layer.cornerRadius = cornerRadius;
    btn.layer.masksToBounds = YES;
    
    btn.layer.borderWidth = (screenScale >= 2.0f) ? 0.5f : 1.0f;
    btn.layer.borderColor = [UIColor clearColor].CGColor;
    
    CAGradientLayer *volumeLayer = [CAGradientLayer layer];
    volumeLayer.name = @"CategorySubtleGloss";
    volumeLayer.contentsScale = screenScale;
    [btn.layer insertSublayer:volumeLayer atIndex:0];
    
    [btn addTarget:self action:@selector(categoryButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)updateCategoryButtonsStyle
{
    NSArray *buttons = @[self.popularButton, self.filmsButton, self.seriesButton];
    for (UIButton *btn in buttons) {
        CAGradientLayer *volumeLayer = nil;
        for (CALayer *layer in btn.layer.sublayers) {
            if ([layer.name isEqualToString:@"CategorySubtleGloss"]) {
                volumeLayer = (CAGradientLayer *)layer;
                break;
            }
        }
        
        if (btn.tag == (NSInteger)self.currentCategory) {
            btn.backgroundColor = [UIColor colorWithRed:0.449f green:0.030f blue:0.047f alpha:1.0f];
            btn.layer.borderColor = [UIColor colorWithRed:0.65f green:0.08f blue:0.11f alpha:0.50f].CGColor;
            [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            
            if (volumeLayer) {
                volumeLayer.locations = @[@(0.0f), @(0.40f), @(1.0f)];
                volumeLayer.colors = @[
                                       (id)[UIColor colorWithWhite:1.0f alpha:0.09f].CGColor,
                                       (id)[UIColor colorWithWhite:1.0f alpha:0.01f].CGColor,
                                       (id)[UIColor colorWithWhite:0.0f alpha:0.10f].CGColor
                                       ];
            }
        } else {
            btn.backgroundColor = [UIColor colorWithRed:0.150f green:0.150f blue:0.161f alpha:1.0f];
            btn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.07f].CGColor;
            [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            
            if (volumeLayer) {
                volumeLayer.locations = @[@(0.0f), @(0.40f), @(1.0f)];
                volumeLayer.colors = @[
                                       (id)[UIColor colorWithWhite:1.0f alpha:0.05f].CGColor,
                                       (id)[UIColor colorWithWhite:1.0f alpha:0.00f].CGColor,
                                       (id)[UIColor colorWithWhite:0.0f alpha:0.04f].CGColor
                                       ];
            }
        }
    }
}

- (void)categoryButtonTapped:(UIButton *)sender
{
    if (self.currentCategory == (HRCatalogCategory)sender.tag && !self.isSearching) return;
    
    self.currentCategory = (HRCatalogCategory)sender.tag;
    [self updateCategoryButtonsStyle];
    
    self.isSearching = NO;
    self.searchBar.text = @"";
    [self.searchBar resignFirstResponder];
    [self.searchBar setShowsCancelButton:NO animated:YES];
    
    [self loadCatalog];
}

#pragma mark - Авторизация и загрузка каталога

- (void)startLoadingProcess
{
    [self.loadingIndicator startAnimating];
    
    HRHTTPClient *client = [HRHTTPClient sharedClient];
    if (client.authMode == HRAuthModePersonal && ![client isLoggedIn]) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSString *login = [defaults stringForKey:@"HR_AUTH_LOGIN"] ?: @"";
        NSString *password = [defaults stringForKey:@"HR_AUTH_PASSWORD"] ?: @"";
        
        if ([login length] > 0 && [password length] > 0) {
            // Каталог загрузится заново после входа, поэтому вход не должен ждать прежнюю загрузку
            [self.catalogRequest cancel];
            self.catalogRequest = nil;
            [self cancelNextPage];
            NSUInteger generation = self.loadGeneration;
            [client loginWithUsername:login
                             password:password
                           completion:^(BOOL success, NSError *error) {
                               if (!success) {
                                   // Без входа каталог может открыться, поэтому загрузку не прерываем
                                   NSString *reason = [error localizedDescription] ?: @"Сервер не принял email или пароль. Проверьте их в настройках.";
                                   UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Не удалось войти"
                                                                                   message:reason
                                                                                  delegate:nil
                                                                         cancelButtonTitle:@"OK"
                                                                         otherButtonTitles:nil];
                                   [alert show];
                               }
                               // За время входа начали поиск или выбрали категорию: этот запрос
                               // стоит в очереди за входом и уйдёт уже с его cookies
                               if (generation != self.loadGeneration) return;
                               [self loadCatalog];
                           }];
            return;
        }
    }
    
    [self loadCatalog];
}

- (void)resetToHomeScreen
{
    BOOL needsReload = self.isSearching || self.currentCategory != HRCatalogCategoryPopular;
    
    self.isSearching = NO;
    self.currentCategory = HRCatalogCategoryPopular;
    self.searchBar.text = @"";
    [self.searchBar resignFirstResponder];
    [self.searchBar setShowsCancelButton:NO animated:NO];
    [self updateCategoryButtonsStyle];
    
    if (needsReload || [self.movies count] == 0) {
        [self loadCatalog];
    } else {
        [self.tableView reloadData];
    }
    // Если список закрыт карточкой, прокрутку никто не увидит
    [self scrollToTopAnimated:(self.view.window != nil)];
}

- (void)scrollToTopAnimated:(BOOL)animated
{
    [self.tableView setContentOffset:CGPointZero animated:animated];
}

- (void)loadCatalog
{
    self.isSearching = NO;
    NSString *path = @"/";
    if (self.currentCategory == HRCatalogCategoryFilms) {
        path = @"/films/";
    } else if (self.currentCategory == HRCatalogCategorySeries) {
        path = @"/series/";
    }
    
    [self loadMoviesFromPath:path searchQuery:nil];
}

- (void)loadMoviesFromPath:(NSString *)path searchQuery:(NSString *)query
{
    self.loadGeneration++;
    NSUInteger generation = self.loadGeneration;
    
    self.messageLabel.hidden = YES;
    [self.loadingIndicator startAnimating];
    
    // Прежний список больше не нужен: освобождаем сетевую очередь, не дожидаясь ответа
    [self.catalogRequest cancel];
    [self cancelNextPage];
    self.catalogRequest = [[HRHTTPClient sharedClient] GET:path htmlParser:^id(NSString *html) {
        return [HRCatalogViewController resultFromHTML:html nextPage:2];
    } completion:^(NSDictionary *result, NSData *data, NSHTTPURLResponse *response, NSError *error) {
        // Уже выбрана другая категория или начат другой поиск
        if (generation != self.loadGeneration) return;
        self.catalogRequest = nil;
        [self.loadingIndicator stopAnimating];
        
        NSInteger statusCode = [response statusCode];
        if (error || [data length] == 0) {
            [self showLoadFailure:[error localizedDescription] ?: @"Сервер вернул пустой ответ." forPath:path];
            return;
        }
        if (statusCode >= 400) {
            [self showLoadFailure:[NSString stringWithFormat:@"Сервер ответил ошибкой (код %ld).", (long)statusCode] forPath:path];
            return;
        }
        
        NSArray *parsedMovies = [result objectForKey:@"movies"];
        if ([parsedMovies count] == 0 && !query) {
            [self showLoadFailure:@"На странице нет фильмов. Возможно, зеркало не работает или требует войти в аккаунт. Проверьте адрес и вход в настройках." forPath:path];
            return;
        }
        
        [self.movies removeAllObjects];
        [self.movies addObjectsFromArray:parsedMovies];
        self.loadedPath = path;
        self.nextPage = [parsedMovies count] > 0 ? [[result objectForKey:@"nextPage"] integerValue] : 0;
        self.nextPageFailed = NO;
        [self.tableView reloadData];
        [self updateNextPageFooter];
        // Список заменён первой страницей: прежнее место в нём ничего не значит
        [self scrollToTopAnimated:NO];
        
        if ([parsedMovies count] == 0) {
            [self showMessage:[NSString stringWithFormat:@"По запросу «%@» ничего не найдено.", query]];
        }
    }];
}

#pragma mark - Следующие страницы

// Вызывается в фоне. nextPage в результате равен 0, если сайт не показывает такую страницу
+ (NSDictionary *)resultFromHTML:(NSString *)html nextPage:(NSInteger)nextPage
{
    BOOL hasNextPage = [HRCatalogParser catalogHTML:html hasPage:nextPage];
    return @{
             @"movies": [HRCatalogParser parseCatalogHTML:html],
             @"nextPage": @(hasNextPage ? nextPage : 0)
             };
}

- (void)loadNextPageIfNeededForRow:(NSInteger)row
{
    if (self.nextPageFailed || row + kRowsBeforeNextPage < (NSInteger)[self.movies count]) return;
    [self loadNextPage];
}

- (void)loadNextPage
{
    // Пока загружается новый список, прежний не продолжаем
    if (self.nextPage <= 0 || self.nextPageRequest || self.catalogRequest || !self.loadedPath) return;
    
    NSInteger page = self.nextPage;
    NSString *path = [HRCatalogParser pathForPage:page ofPath:self.loadedPath];
    self.nextPageFailed = NO;
    
    self.nextPageRequest = [[HRHTTPClient sharedClient] GET:path htmlParser:^id(NSString *html) {
        return [HRCatalogViewController resultFromHTML:html nextPage:page + 1];
    } completion:^(NSDictionary *result, NSData *data, NSHTTPURLResponse *response, NSError *error) {
        self.nextPageRequest = nil;
        
        NSArray *parsedMovies = [result objectForKey:@"movies"];
        if (error || [parsedMovies count] == 0) {
            NSLog(@"[HRCatalog] Страница %ld не загрузилась: код %ld, %@", (long)page, (long)[response statusCode], [error localizedDescription]);
            self.nextPageFailed = YES;
            [self updateNextPageFooter];
            return;
        }
        
        // До вставки строк: она сама может запросить следующую страницу
        self.nextPage = [[result objectForKey:@"nextPage"] integerValue];
        NSInteger added = [self appendMovies:parsedMovies];
        // Ничего нового: сайт повторяет прежнюю страницу, дальше идти незачем
        if (added == 0) self.nextPage = 0;
        NSLog(@"[HRCatalog] Страница %ld: новых %ld, следующая %ld", (long)page, (long)added, (long)self.nextPage);
        [self updateNextPageFooter];
    }];
    [self updateNextPageFooter];
}

// Пока листают, на сайте появляются новые фильмы и список сдвигается, поэтому повторы пропускаем
- (NSInteger)appendMovies:(NSArray *)newMovies
{
    NSMutableSet *knownLinks = [NSMutableSet set];
    for (HRMovie *movie in self.movies) {
        if (movie.detailURLString) [knownLinks addObject:movie.detailURLString];
    }
    
    NSMutableArray *indexPaths = [NSMutableArray array];
    for (HRMovie *movie in newMovies) {
        if (!movie.detailURLString || [knownLinks containsObject:movie.detailURLString]) continue;
        [knownLinks addObject:movie.detailURLString];
        [indexPaths addObject:[NSIndexPath indexPathForRow:[self.movies count] inSection:0]];
        [self.movies addObject:movie];
    }
    
    // Без reloadData: он заново загрузил бы видимые постеры, и они мигнули бы
    if ([indexPaths count] > 0) {
        [self.tableView insertRowsAtIndexPaths:indexPaths withRowAnimation:UITableViewRowAnimationNone];
    }
    return [indexPaths count];
}

- (void)cancelNextPage
{
    [self.nextPageRequest cancel];
    self.nextPageRequest = nil;
    [self updateNextPageFooter];
}

// Строка под списком: индикатор загрузки или предложение повторить
- (void)updateNextPageFooter
{
    if (self.nextPage <= 0) {
        self.tableView.tableFooterView = nil;
        return;
    }
    
    if (!self.nextPageFooter) {
        self.nextPageFooter = [UIButton buttonWithType:UIButtonTypeCustom];
        self.nextPageFooter.frame = CGRectMake(0.0f, 0.0f, self.tableView.bounds.size.width, 60.0f);
        self.nextPageFooter.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.nextPageFooter.titleLabel.font = [UIFont systemFontOfSize:15.0f];
        [self.nextPageFooter setTitleColor:[UIColor colorWithWhite:0.75f alpha:1.0f] forState:UIControlStateNormal];
        [self.nextPageFooter addTarget:self action:@selector(loadNextPage) forControlEvents:UIControlEventTouchUpInside];
        
        self.nextPageIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        self.nextPageIndicator.center = CGPointMake(self.nextPageFooter.bounds.size.width / 2.0f, 30.0f);
        self.nextPageIndicator.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [self.nextPageFooter addSubview:self.nextPageIndicator];
    }
    
    if (self.nextPageRequest) {
        [self.nextPageIndicator startAnimating];
    } else {
        [self.nextPageIndicator stopAnimating];
    }
    NSString *title = self.nextPageFailed && !self.nextPageRequest ? @"Не удалось загрузить. Нажмите, чтобы повторить" : nil;
    [self.nextPageFooter setTitle:title forState:UIControlStateNormal];
    
    if (self.tableView.tableFooterView != self.nextPageFooter) {
        CGRect frame = self.nextPageFooter.frame;
        frame.size.width = self.tableView.bounds.size.width;
        self.nextPageFooter.frame = frame;
        self.tableView.tableFooterView = self.nextPageFooter;
    }
}

- (void)showMessage:(NSString *)message
{
    self.messageLabel.text = message;
    self.messageLabel.hidden = NO;
}

- (void)showLoadFailure:(NSString *)message forPath:(NSString *)path
{
    // Не удалось обновить открытый список: оставляем его и только сообщаем об ошибке
    if ([self.movies count] > 0 && [path isEqualToString:self.loadedPath]) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Не удалось обновить"
                                                        message:message
                                                       delegate:nil
                                              cancelButtonTitle:@"OK"
                                              otherButtonTitles:nil];
        [alert show];
        return;
    }
    
    [self.movies removeAllObjects];
    self.loadedPath = nil;
    self.nextPage = 0;
    [self.tableView reloadData];
    [self updateNextPageFooter];
    [self showMessage:[NSString stringWithFormat:@"%@\n\nНажмите «Обновить», чтобы попробовать снова.", message]];
}

- (void)performSearchWithQuery:(NSString *)query
{
    if ([query length] == 0) return;
    
    self.isSearching = YES;
    
    NSString *escapedQuery = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(
                                                                                                   kCFAllocatorDefault,
                                                                                                   (__bridge CFStringRef)query,
                                                                                                   NULL,
                                                                                                   CFSTR(":/?#[]@!$&'()*+,;="),
                                                                                                   kCFStringEncodingUTF8
                                                                                                   );
    
    NSString *searchPath = [NSString stringWithFormat:@"/search/?do=search&subaction=search&q=%@", escapedQuery];
    
    [self loadMoviesFromPath:searchPath searchQuery:query];
}

#pragma mark - Поиск и категории при прокрутке

- (void)moveHeaderToY:(CGFloat)y
{
    CGRect frame = self.headerContainer.frame;
    if (frame.origin.y == y) return;
    frame.origin.y = y;
    self.headerContainer.frame = frame;
}

// Выше подниматься нельзя: в начале списка открылось бы пустое место
- (CGFloat)hiddenHeaderY
{
    return MAX(-self.headerContainer.frame.size.height, -MAX(0.0f, self.tableView.contentOffset.y));
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView
{
    if (scrollView != self.tableView) return;
    
    CGFloat offset = scrollView.contentOffset.y;
    if (offset <= 0.0f) {
        // Начало списка: двигаемся вместе с ним, как обычный заголовок таблицы
        self.lastScrollOffset = offset;
        [self moveHeaderToY:-offset];
        return;
    }
    
    // Отскок в конце списка не считаем прокруткой вниз
    CGFloat maxOffset = MAX(0.0f, scrollView.contentSize.height - scrollView.bounds.size.height);
    CGFloat current = MIN(offset, maxOffset);
    CGFloat y = self.headerContainer.frame.origin.y - (current - self.lastScrollOffset);
    self.lastScrollOffset = current;
    [self moveHeaderToY:MIN(0.0f, MAX(y, [self hiddenHeaderY]))];
}

// Наполовину видимое меню показываем целиком или убираем
- (void)settleHeader
{
    CGFloat y = self.headerContainer.frame.origin.y;
    CGFloat hiddenY = [self hiddenHeaderY];
    if (y >= 0.0f || y <= hiddenY) return;
    
    CGFloat target = (y > -self.headerContainer.frame.size.height / 2.0f) ? 0.0f : hiddenY;
    [UIView animateWithDuration:0.2 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        [self moveHeaderToY:target];
    } completion:nil];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (scrollView == self.tableView && !decelerate) [self settleHeader];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    if (scrollView == self.tableView) [self settleHeader];
}

#pragma mark - UISearchBarDelegate

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [searchBar resignFirstResponder];
    [self performSearchWithQuery:searchBar.text];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar
{
    searchBar.text = @"";
    [searchBar resignFirstResponder];
    [searchBar setShowsCancelButton:NO animated:YES];
    [self loadCatalog];
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar
{
    [searchBar setShowsCancelButton:YES animated:YES];
}

- (void)searchBarTextDidEndEditing:(UISearchBar *)searchBar
{
    if ([searchBar.text length] == 0) {
        [searchBar setShowsCancelButton:NO animated:YES];
    }
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return [self.movies count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *CellIdentifier = @"HRMovieCustomCell";
    HRMovieCell *cell = (HRMovieCell *)[tableView dequeueReusableCellWithIdentifier:CellIdentifier];
    if (cell == nil) {
        cell = [[HRMovieCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:CellIdentifier];
    }
    
    HRMovie *movie = nil;
    if (indexPath.row < [self.movies count]) {
        movie = [self.movies objectAtIndex:indexPath.row];
        [cell configureWithMovie:movie];
    }
    
    [cell loadPosterForMovie:movie];
    
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
    [self loadNextPageIfNeededForRow:indexPath.row];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.searchBar resignFirstResponder];
    
    HRMovie *selectedMovie = [self.movies objectAtIndex:indexPath.row];
    
    HRMovie *movieToPass = [[HRMovie alloc] init];
    movieToPass.movieId = selectedMovie.movieId;
    movieToPass.title = selectedMovie.title;
    movieToPass.detailURLString = selectedMovie.detailURLString;
    movieToPass.posterURLString = selectedMovie.posterURLString;
    movieToPass.info = selectedMovie.info;
    movieToPass.isSeries = selectedMovie.isSeries;
    movieToPass.rating = selectedMovie.rating;
    
    // Сетевая очередь одна: карточка не должна ждать следующую страницу списка
    [self cancelNextPage];
    
    HRMovieDetailViewController *detailVC = [[HRMovieDetailViewController alloc] initWithMovie:movieToPass];
    [self.navigationController pushViewController:detailVC animated:YES];
}

@end