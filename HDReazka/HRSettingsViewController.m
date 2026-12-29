#import "HRSettingsViewController.h"
#import "HRDownloadManager.h"
#import "HRHTTPClient.h"
#import "HRApplicationReset.h"
#import "HRPublicAuthViewController.h"
#import "HRWelcomeViewController.h"
#import "AnubisSolver.h"
#import "HRSettingsCells.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kHRPreferredQualityKey = @"HR_DEFAULT_QUALITY";

typedef NS_ENUM(NSInteger, HRSettingsSection) {
    HRSettingsSectionConnectionMode = 0, // Режим подключения
    HRSettingsSectionAuthDetails = 1,    // Домен, логин/пароль или кнопка
    HRSettingsSectionDefaultQuality = 2, // Качество видео по умолчанию
    HRSettingsSectionPlayback = 3,       // Воспроизведение и загрузки
    HRSettingsSectionAbout = 4,          // Справка / О приложении
    HRSettingsSectionReset = 5,          // Сброс данных
    HRSettingsSectionCount = 6
};

#pragma mark - Контроллер настроек

@interface HRSettingsViewController () <UITextFieldDelegate, UIAlertViewDelegate>

@property (nonatomic, strong) UISwitch *modeSwitch;
@property (nonatomic, strong) UISwitch *anubisSolverSwitch;
@property (nonatomic, strong) UISwitch *autoPlaySwitch;
@property (nonatomic, strong) UISwitch *backgroundDownloadSwitch;
@property (nonatomic, strong) UISwitch *downloadSubtitlesSwitch;
@property (nonatomic, strong) UITextField *domainField;
@property (nonatomic, strong) UITextField *loginField;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic, strong) UITextField *publicDomainField;
@property (nonatomic, strong) NSArray *qualities;
@property (nonatomic, copy) NSString *selectedQuality;

@property (nonatomic, strong) UIView *anubisOverlayView;
@property (nonatomic, strong) UIActivityIndicatorView *anubisSpinner;

- (UIImage *)drawRedCheckmark;

@end

@implementation HRSettingsViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Настройки";
    self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.07 blue:0.07 alpha:1.0];
    
    self.qualities = @[@"360p", @"480p", @"720p", @"1080p"];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.selectedQuality = [defaults stringForKey:kHRPreferredQualityKey] ?: @"720p";
    
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:1.0];
    
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.separatorColor = [UIColor clearColor];
    
    UIView *bgView = [[UIView alloc] initWithFrame:self.tableView.bounds];
    bgView.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:1.0];
    self.tableView.backgroundView = bgView;
    [self.view addSubview:self.tableView];
    
    CGFloat fieldWidth = self.view.bounds.size.width - 130;
    
    NSString *savedPersonalDomain = [defaults stringForKey:kHRPersonalBaseURLKey];
    if (!savedPersonalDomain || [savedPersonalDomain length] == 0) {
        savedPersonalDomain = [defaults stringForKey:@"HR_MIRROR_DOMAIN"] ?: @"https://rezka.fi";
    }
    
    self.domainField = [[UITextField alloc] initWithFrame:CGRectMake(110, 10, fieldWidth, 26)];
    self.domainField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.domainField.placeholder = @"https://rezka.fi";
    self.domainField.text = savedPersonalDomain;
    self.domainField.textColor = [UIColor whiteColor];
    self.domainField.delegate = self;
    self.domainField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.domainField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    
    self.loginField = [[UITextField alloc] initWithFrame:CGRectMake(110, 10, fieldWidth, 26)];
    self.loginField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.loginField.placeholder = @"Email / Логин";
    self.loginField.text = [defaults stringForKey:@"HR_AUTH_LOGIN"];
    self.loginField.textColor = [UIColor whiteColor];
    self.loginField.delegate = self;
    self.loginField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.loginField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    
    self.passwordField = [[UITextField alloc] initWithFrame:CGRectMake(110, 10, fieldWidth, 26)];
    self.passwordField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.passwordField.placeholder = @"Пароль";
    self.passwordField.text = [defaults stringForKey:@"HR_AUTH_PASSWORD"];
    self.passwordField.textColor = [UIColor whiteColor];
    self.passwordField.secureTextEntry = YES;
    self.passwordField.delegate = self;
    
    NSString *savedPublicDomain = [defaults stringForKey:kHRPublicBaseURLKey];
    if (!savedPublicDomain || [savedPublicDomain length] == 0) {
        savedPublicDomain = ([HRHTTPClient sharedClient].authMode == HRAuthModePublic && [HRHTTPClient sharedClient].baseURLString)
        ? [HRHTTPClient sharedClient].baseURLString
        : @"https://rezka.ag";
    }
    
    self.publicDomainField = [[UITextField alloc] initWithFrame:CGRectMake(110, 10, fieldWidth, 26)];
    self.publicDomainField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.publicDomainField.placeholder = @"https://rezka.ag";
    self.publicDomainField.text = savedPublicDomain;
    self.publicDomainField.textColor = [UIColor whiteColor];
    self.publicDomainField.delegate = self;
    self.publicDomainField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.publicDomainField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    
    // Переключатель режима
    self.modeSwitch = [[UISwitch alloc] init];
    self.modeSwitch.on = ([HRHTTPClient sharedClient].authMode != HRAuthModePublic);
    self.modeSwitch.onTintColor = [UIColor colorWithRed:0.62 green:0.08 blue:0.08 alpha:1.0];
    [self.modeSwitch addTarget:self action:@selector(modeSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    
    // Переключатель AnubisSolver (нативно) / Web Port (WK26)
    self.anubisSolverSwitch = [[UISwitch alloc] init];
    if ([defaults objectForKey:kHRUseAnubisSolverKey] == nil) {
        self.anubisSolverSwitch.on = YES; // AnubisSolver по умолчанию
    } else {
        self.anubisSolverSwitch.on = [defaults boolForKey:kHRUseAnubisSolverKey];
    }
    self.anubisSolverSwitch.onTintColor = [UIColor colorWithRed:0.62 green:0.08 blue:0.08 alpha:1.0];
    [self.anubisSolverSwitch addTarget:self action:@selector(anubisSolverSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    
    // Переключатель автовоспроизведения
    self.autoPlaySwitch = [[UISwitch alloc] init];
    self.autoPlaySwitch.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"HR_AUTOPLAY_NEXT_EPISODE"];
    self.autoPlaySwitch.onTintColor = [UIColor colorWithRed:0.62 green:0.08 blue:0.08 alpha:1.0];
    [self.autoPlaySwitch addTarget:self action:@selector(autoPlaySwitchChanged:) forControlEvents:UIControlEventValueChanged];
    
    // Переключатель фоновой загрузки (по умолчанию выключен)
    self.backgroundDownloadSwitch = [[UISwitch alloc] init];
    self.backgroundDownloadSwitch.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"HR_BACKGROUND_AUDIO_ENABLED"];
    self.backgroundDownloadSwitch.onTintColor = [UIColor colorWithRed:0.62 green:0.08 blue:0.08 alpha:1.0];
    [self.backgroundDownloadSwitch addTarget:self action:@selector(backgroundDownloadSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    
    self.downloadSubtitlesSwitch = [[UISwitch alloc] init];
    self.downloadSubtitlesSwitch.on = [[NSUserDefaults standardUserDefaults] boolForKey:kHRDownloadSubtitlesKey];
    self.downloadSubtitlesSwitch.onTintColor = [UIColor colorWithRed:0.62 green:0.08 blue:0.08 alpha:1.0];
    [self.downloadSubtitlesSwitch addTarget:self action:@selector(downloadSubtitlesSwitchChanged:) forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)modeSwitchChanged:(UISwitch *)sender
{
    [self.view endEditing:YES];
    if (sender.on) {
        NSString *url = [self.domainField.text length] > 0 ? self.domainField.text : @"https://rezka.fi";
        [[HRHTTPClient sharedClient] switchToMode:HRAuthModePersonal newBaseURL:url];
        self.domainField.text = [HRHTTPClient sharedClient].baseURLString;
    } else {
        NSString *url = [self.publicDomainField.text length] > 0 ? self.publicDomainField.text : @"https://rezka.ag";
        [[HRHTTPClient sharedClient] switchToMode:HRAuthModePublic newBaseURL:url];
        self.publicDomainField.text = [HRHTTPClient sharedClient].baseURLString;
    }
    [self.tableView reloadData];
}

- (void)anubisSolverSwitchChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kHRUseAnubisSolverKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)autoPlaySwitchChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:@"HR_AUTOPLAY_NEXT_EPISODE"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)downloadSubtitlesSwitchChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kHRDownloadSubtitlesKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)backgroundDownloadSwitchChanged:(UISwitch *)sender
{
    NSLog(@"[Settings] Тумблер фоновой загрузки переключен в: %@", sender.isOn ? @"ВКЛ" : @"ВЫКЛ");
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:@"HR_BACKGROUND_AUDIO_ENABLED"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"HRBackgroundAudioSettingChanged" object:@(sender.isOn)];
}

#pragma mark - Красная галочка

- (UIImage *)drawRedCheckmark
{
    CGSize size = CGSizeMake(16.0f, 14.0f);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0f);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(2.0f, 7.0f)];
    [path addLineToPoint:CGPointMake(6.5f, 12.0f)];
    [path addLineToPoint:CGPointMake(14.5f, 2.0f)];
    path.lineWidth = 2.5f;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithRed:0.95f green:0.25f blue:0.25f alpha:1.0f] setStroke];
    [path stroke];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

#pragma mark - Table View Data Source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return HRSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch ((HRSettingsSection)section) {
        case HRSettingsSectionConnectionMode:
            return 1;
        case HRSettingsSectionAuthDetails:
            return self.modeSwitch.on ? 4 : 3;
        case HRSettingsSectionDefaultQuality:
            return [self.qualities count];
        case HRSettingsSectionPlayback:
            return 3;
        case HRSettingsSectionAbout:
            return 1;
        case HRSettingsSectionReset:
            return 2;
        default:
            return 0;
    }
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    UILabel *headerLabel = [[UILabel alloc] initWithFrame:CGRectMake(15, 8, tableView.bounds.size.width - 30, 24)];
    headerLabel.font = [UIFont boldSystemFontOfSize:(UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 16.0f : 15.0f];
    headerLabel.textColor = [UIColor colorWithWhite:0.85f alpha:1.0f];
    headerLabel.backgroundColor = [UIColor clearColor];
    
    switch ((HRSettingsSection)section) {
        case HRSettingsSectionConnectionMode:
            headerLabel.text = @"Режим подключения";
            break;
        case HRSettingsSectionAuthDetails:
            headerLabel.text = self.modeSwitch.on ? @"Сервер и учетная запись" : @"Публичный доступ без аккаунта";
            break;
        case HRSettingsSectionDefaultQuality:
            headerLabel.text = @"Качество видео по умолчанию";
            break;
        case HRSettingsSectionPlayback:
            headerLabel.text = @"Воспроизведение и загрузки";
            break;
        case HRSettingsSectionAbout:
            headerLabel.text = @"О приложении";
            break;
        case HRSettingsSectionReset:
            headerLabel.text = @"Сброс данных";
            break;
        default:
            return nil;
    }
    
    UIView *headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 36)];
    [headerView addSubview:headerLabel];
    return headerView;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section
{
    return 36.0f;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == HRSettingsSectionConnectionMode || indexPath.section == HRSettingsSectionPlayback) {
        return 48.0f;
    } else if (indexPath.section == HRSettingsSectionAuthDetails) {
        if ((self.modeSwitch.on && indexPath.row == 3) || (!self.modeSwitch.on && indexPath.row == 2)) {
            return 56.0f;
        } else if (!self.modeSwitch.on && indexPath.row == 1) {
            return 48.0f;
        }
    } else if (indexPath.section == HRSettingsSectionReset || indexPath.section == HRSettingsSectionAbout) {
        return 48.0f;
    }
    return 44.0f;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
    cell.backgroundColor = [UIColor clearColor];
    if ([cell isKindOfClass:[HRSettingsMenuButtonCell class]] || [cell isKindOfClass:[HRSettingsSwitchCell class]]) {
        cell.backgroundView = nil;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    // 1. Пункты с переключателями
    if (indexPath.section == HRSettingsSectionConnectionMode ||
        indexPath.section == HRSettingsSectionPlayback ||
        (indexPath.section == HRSettingsSectionAuthDetails && !self.modeSwitch.on && indexPath.row == 1)) {
        static NSString *switchCellID = @"HRSettingsSwitchCellID";
        HRSettingsSwitchCell *sCell = [tableView dequeueReusableCellWithIdentifier:switchCellID];
        if (!sCell) {
            sCell = [[HRSettingsSwitchCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:switchCellID];
        }
        
        if (indexPath.section == HRSettingsSectionConnectionMode) {
            [sCell attachSwitch:self.modeSwitch title:@"Персональный аккаунт"];
        } else if (indexPath.section == HRSettingsSectionAuthDetails) {
            [sCell attachSwitch:self.anubisSolverSwitch title:@"AnubisSolver (нативно)"];
        } else {
            if (indexPath.row == 0) {
                [sCell attachSwitch:self.autoPlaySwitch title:@"Автопереключение серий"];
            } else if (indexPath.row == 1) {
                [sCell attachSwitch:self.backgroundDownloadSwitch title:@"Загрузка в фоне"];
            } else {
                [sCell attachSwitch:self.downloadSubtitlesSwitch title:@"Скачивать субтитры"];
            }
        }
        return sCell;
    }
    
    // 2. Красные кнопки действий
    BOOL isAuthButton = (indexPath.section == HRSettingsSectionAuthDetails &&
                         ((self.modeSwitch.on && indexPath.row == 3) || (!self.modeSwitch.on && indexPath.row == 2)));
    BOOL isResetButton = (indexPath.section == HRSettingsSectionReset);
    BOOL isAboutButton = (indexPath.section == HRSettingsSectionAbout);
    
    if (isAuthButton || isResetButton || isAboutButton) {
        static NSString *btnCellID = @"HRSettingsMenuButtonCellID";
        HRSettingsMenuButtonCell *btnCell = [tableView dequeueReusableCellWithIdentifier:btnCellID];
        if (!btnCell) {
            btnCell = [[HRSettingsMenuButtonCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:btnCellID];
        }
        
        btnCell.titleLabel.textColor = [UIColor whiteColor];
        
        if (indexPath.section == HRSettingsSectionAuthDetails) {
            btnCell.topInset = 10.0f;
            btnCell.bottomInset = 4.0f;
            btnCell.titleLabel.text = self.modeSwitch.on ? @"Войти / Авторизоваться" : @"Авторизация";
        } else if (indexPath.section == HRSettingsSectionAbout) {
            btnCell.topInset = 4.0f;
            btnCell.bottomInset = 4.0f;
            btnCell.titleLabel.text = @"Справка и возможности";
        } else {
            btnCell.topInset = 4.0f;
            btnCell.bottomInset = 4.0f;
            if (indexPath.row == 0) {
                btnCell.titleLabel.text = @"Сбросить авторизацию";
            } else {
                btnCell.titleLabel.text = @"Полный сброс приложения";
            }
        }
        return btnCell;
    }
    
    // 3. Стандартные строки полей ввода и выбора качества
    static NSString *cellID = @"DarkSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cellID];
        
        HRGroupedCellBackgroundView *bgView = [[HRGroupedCellBackgroundView alloc] initWithFrame:cell.bounds];
        cell.backgroundView = bgView;
        
        HRGroupedCellBackgroundView *selBgView = [[HRGroupedCellBackgroundView alloc] initWithFrame:cell.bounds];
        selBgView.isSelectedBackground = YES;
        cell.selectedBackgroundView = selBgView;
    }
    
    for (UIView *v in cell.contentView.subviews) {
        if (v == self.domainField || v == self.loginField || v == self.passwordField || v == self.publicDomainField) {
            [v removeFromSuperview];
        }
    }
    
    cell.textLabel.text = nil;
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16.0f];
    cell.detailTextLabel.text = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = [UIColor clearColor];
    
    HRGroupCellPosition pos = HRGroupCellPositionMiddle;
    
    switch ((HRSettingsSection)indexPath.section) {
        case HRSettingsSectionAuthDetails: {
            if (self.modeSwitch.on) {
                if (indexPath.row == 0) {
                    pos = HRGroupCellPositionTop;
                    cell.textLabel.text = @"Зеркало:";
                    [cell.contentView addSubview:self.domainField];
                } else if (indexPath.row == 1) {
                    pos = HRGroupCellPositionMiddle;
                    cell.textLabel.text = @"Email:";
                    [cell.contentView addSubview:self.loginField];
                } else if (indexPath.row == 2) {
                    pos = HRGroupCellPositionBottom;
                    cell.textLabel.text = @"Пароль:";
                    [cell.contentView addSubview:self.passwordField];
                }
            } else {
                if (indexPath.row == 0) {
                    pos = HRGroupCellPositionSingle;
                    cell.textLabel.text = @"Домен:";
                    [cell.contentView addSubview:self.publicDomainField];
                }
            }
            break;
        }
        case HRSettingsSectionDefaultQuality: {
            NSString *q = [self.qualities objectAtIndex:indexPath.row];
            cell.textLabel.text = q;
            cell.selectionStyle = UITableViewCellSelectionStyleGray;
            
            if (indexPath.row == 0) {
                pos = HRGroupCellPositionTop;
            } else if (indexPath.row == [self.qualities count] - 1) {
                pos = HRGroupCellPositionBottom;
            } else {
                pos = HRGroupCellPositionMiddle;
            }
            
            if ([q isEqualToString:self.selectedQuality]) {
                cell.textLabel.textColor = [UIColor colorWithRed:0.95f green:0.25f blue:0.25f alpha:1.0f];
                UIImageView *checkView = [[UIImageView alloc] initWithImage:[self drawRedCheckmark]];
                cell.accessoryView = checkView;
                cell.accessoryType = UITableViewCellAccessoryNone;
            } else {
                cell.textLabel.textColor = [UIColor whiteColor];
                cell.accessoryView = nil;
                cell.accessoryType = UITableViewCellAccessoryNone;
            }
            break;
        }
        default:
            break;
    }
    
    if ([cell.backgroundView isKindOfClass:[HRGroupedCellBackgroundView class]]) {
        [(HRGroupedCellBackgroundView *)cell.backgroundView setPosition:pos];
    }
    if ([cell.selectedBackgroundView isKindOfClass:[HRGroupedCellBackgroundView class]]) {
        [(HRGroupedCellBackgroundView *)cell.selectedBackgroundView setPosition:pos];
    }
    
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.view endEditing:YES];
    
    switch ((HRSettingsSection)indexPath.section) {
        case HRSettingsSectionAuthDetails: {
            if (self.modeSwitch.on && indexPath.row == 3) {
                [self performLogin];
            } else if (!self.modeSwitch.on && indexPath.row == 2) {
                [self launchPublicAuthModule];
            }
            break;
        }
        case HRSettingsSectionDefaultQuality: {
            self.selectedQuality = [self.qualities objectAtIndex:indexPath.row];
            [[NSUserDefaults standardUserDefaults] setObject:self.selectedQuality forKey:kHRPreferredQualityKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
            [self.tableView reloadData];
            break;
        }
        case HRSettingsSectionAbout: {
            [self showWelcomeScreen];
            break;
        }
        case HRSettingsSectionReset: {
            if (indexPath.row == 0) {
                [self promptAuthReset];
            } else if (indexPath.row == 1) {
                [self promptFullReset];
            }
            break;
        }
        default:
            break;
    }
}

- (void)showWelcomeScreen
{
    HRWelcomeViewController *welcomeVC = [[HRWelcomeViewController alloc] init];
    welcomeVC.textFileName = @"FAQText";
    welcomeVC.displayTitle = @"СПРАВКА";
    welcomeVC.displaySubtitle = @"ОТВЕТЫ НА ВОПРОСЫ И ВОЗМОЖНОСТИ";
    
    UINavigationController *nav = [[HRNavigationController alloc] initWithRootViewController:welcomeVC];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)msg
{
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:title message:msg delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
    [a show];
}

#pragma mark - Авторизация (Персональный режим)

- (void)performLogin
{
    NSString *login = [self.loginField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *password = self.passwordField.text;
    NSString *domain = [self.domainField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    
    if (login.length == 0 || password.length == 0) {
        [self showAlertTitle:@"Внимание" message:@"Пожалуйста, введите Email и Пароль."];
        return;
    }
    
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:login forKey:@"HR_AUTH_LOGIN"];
    [defaults setObject:password forKey:@"HR_AUTH_PASSWORD"];
    if (domain.length > 0) {
        [[HRHTTPClient sharedClient] switchToMode:HRAuthModePersonal newBaseURL:domain];
        self.domainField.text = [HRHTTPClient sharedClient].baseURLString;
    }
    [defaults synchronize];
    
    [[HRHTTPClient sharedClient] loginWithUsername:login
                                          password:password
                                        completion:^(BOOL success, NSError *error) {
                                            if (error) {
                                                [self showAlertTitle:@"Ошибка сети" message:error.localizedDescription ?: @"Не удалось связаться с сервером."];
                                                return;
                                            }
                                            
                                            if (success) {
                                                [[NSNotificationCenter defaultCenter] postNotificationName:@"HRNeedReloadCatalogNotification" object:nil];
                                                [self showAlertTitle:@"Успех" message:@"Авторизация прошла успешно. Приложение использует персональное зеркало."];
                                            } else {
                                                [self showAlertTitle:@"Ошибка" message:@"Неверный логин или пароль. Попробуйте еще раз."];
                                            }
                                        }];
}

#pragma mark - HUD-оверлей для AnubisSolver

- (void)showAnubisHUDWithText:(NSString *)text
{
    if (self.anubisOverlayView) {
        return;
    }
    
    UIView *container = self.navigationController ? self.navigationController.view : self.view;
    UIView *overlay = [[UIView alloc] initWithFrame:container.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.45f];
    overlay.userInteractionEnabled = YES;
    
    CGFloat boxW = 220.0f;
    CGFloat boxH = 110.0f;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(floorf((overlay.bounds.size.width - boxW) / 2.0f),
                                                           floorf((overlay.bounds.size.height - boxH) / 2.0f),
                                                           boxW,
                                                           boxH)];
    box.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
    UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    box.backgroundColor = [UIColor colorWithWhite:0.10f alpha:0.92f];
    box.layer.cornerRadius = 12.0f;
    box.layer.masksToBounds = YES;
    box.layer.borderWidth = 1.0f;
    box.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.15f].CGColor;
    
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    spinner.center = CGPointMake(floorf(boxW / 2.0f), 38.0f);
    [spinner startAnimating];
    [box addSubview:spinner];
    
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(12.0f, 66.0f, boxW - 24.0f, 34.0f)];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont boldSystemFontOfSize:13.0f];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    label.text = text ?: @"Проходим проверку Anubis...";
    [box addSubview:label];
    
    [overlay addSubview:box];
    [container addSubview:overlay];
    
    self.anubisOverlayView = overlay;
    self.anubisSpinner = spinner;
}

- (void)hideAnubisHUD
{
    if (self.anubisSpinner) {
        [self.anubisSpinner stopAnimating];
        self.anubisSpinner = nil;
    }
    if (self.anubisOverlayView) {
        [self.anubisOverlayView removeFromSuperview];
        self.anubisOverlayView = nil;
    }
}

#pragma mark - Запуск выделенного модуля авторизации (Публичный режим)

- (void)launchPublicAuthModule
{
    NSString *publicUrl = [self.publicDomainField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (publicUrl.length == 0) publicUrl = @"https://rezka.ag";
    
    [[HRHTTPClient sharedClient] switchToMode:HRAuthModePublic newBaseURL:publicUrl];
    self.publicDomainField.text = [HRHTTPClient sharedClient].baseURLString;
    [[NSUserDefaults standardUserDefaults] synchronize];
    
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL useAnubis = ([defaults objectForKey:kHRUseAnubisSolverKey] == nil) ? YES : [defaults boolForKey:kHRUseAnubisSolverKey];
    
    if (useAnubis) {
        // Нативный режим: НЕ открываем UIWebView, показываем HUD-оверлей и решаем Anubis напрямую
        [self showAnubisHUDWithText:@"Проходим проверку Anubis..."];
        
        NSString *urlString = [HRHTTPClient sharedClient].baseURLString;
        NSURL *targetURL = [NSURL URLWithString:urlString];
        NSString *ua = [HRHTTPClient sharedClient].customUserAgent ?: kHRPublicUserAgent;
        
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            BOOL solved = [AnubisSolver passURL:targetURL userAgent:ua];
            BOOL hasSession = [[HRHTTPClient sharedClient] hasSessionCookies];
            
            dispatch_async(dispatch_get_main_queue(), ^{
                [self hideAnubisHUD];
                
                if (solved && hasSession) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"HRNeedReloadCatalogNotification" object:nil];
                    [self showAlertTitle:@"Успех" message:@"Проверка Anubis пройдена нативно. Сессия получена."];
                } else if (solved) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"HRNeedReloadCatalogNotification" object:nil];
                    [self showAlertTitle:@"Готово" message:@"Проверка пройдена, но сессионные cookies не обнаружены. Проверьте консоль."];
                } else {
                    [self showAlertTitle:@"Ошибка AnubisSolver"
                                 message:@"Не удалось пройти проверку нативно. Выключите тумблер AnubisSolver, чтобы использовать Web Port (WK26)."];
                }
            });
        });
        return;
    }
    
    // Режим Web Port (WK26): открываем UIWebView как раньше
    HRPublicAuthViewController *authVC = [[HRPublicAuthViewController alloc] init];
    authVC.targetURLString = [HRHTTPClient sharedClient].baseURLString;
    
    UINavigationController *nav = [[HRNavigationController alloc] initWithRootViewController:authVC];
    nav.navigationBar.barStyle = UIBarStyleBlack;
    
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Сброс авторизации и полный сброс приложения

- (void)promptAuthReset
{
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Сброс авторизации"
                                                    message:@"Будут удалены сохранённые логин, пароль и cookies HDRezka. История, избранное, загрузки, зеркало и остальные настройки останутся. Продолжить?"
                                                   delegate:self
                                          cancelButtonTitle:@"Отмена"
                                          otherButtonTitles:@"Сбросить", nil];
    alert.tag = 998;
    [alert show];
}

- (void)promptFullReset
{
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Внимание"
                                                    message:@"Это удалит всю историю, избранное, скачанные файлы, авторизацию и настройки. Приложение вернётся к заводскому состоянию. Продолжить?"
                                                   delegate:self
                                          cancelButtonTitle:@"Отмена"
                                          otherButtonTitles:@"Сбросить", nil];
    alert.tag = 999;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if (buttonIndex == alertView.cancelButtonIndex) {
        return;
    }
    
    if (alertView.tag == 998) {
        [[HRHTTPClient sharedClient] performAuthReset];
        self.loginField.text = @"";
        self.passwordField.text = @"";
        [self.tableView reloadData];
        
        [self showAlertTitle:@"Авторизация сброшена"
                     message:@"Сохранённые данные входа и сессия HDRezka удалены. При следующем входе введите логин и пароль заново."];
    } else if (alertView.tag == 999) {
        NSString *errorMsg = nil;
        if (![HRApplicationReset performWithErrorMessage:&errorMsg]) {
            [self showAlertTitle:@"Сброс не выполнен" message:errorMsg ?: @"Произошла ошибка при сбросе данных."];
            return;
        }
        
        self.selectedQuality = @"720p";
        self.domainField.text = @"https://rezka.fi";
        self.loginField.text = @"";
        self.passwordField.text = @"";
        self.publicDomainField.text = @"https://rezka.ag";
        self.modeSwitch.on = YES;
        self.anubisSolverSwitch.on = YES;
        self.autoPlaySwitch.on = NO;
        self.backgroundDownloadSwitch.on = NO;
        self.downloadSubtitlesSwitch.on = NO;
        [self.tableView reloadData];
        
        [self showAlertTitle:@"Сброс завершён"
                     message:@"Приложение полностью очищено. Рекомендуется перезапустить приложение (закрыть в многозадачности)."];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    [textField resignFirstResponder];
    return YES;
}

@end