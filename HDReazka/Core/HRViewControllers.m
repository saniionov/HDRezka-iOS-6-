#import "HRViewControllers.h"

// Те же ориентации, что в Info.plist: iPad — все, iPhone — все, кроме перевёрнутой
static BOOL HRShouldAutorotate(UIInterfaceOrientation orientation)
{
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) return YES;
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

// На iOS 5 реализация didReceiveMemoryWarning в UIViewController выгружает view
static BOOL HRSystemUnloadsViews(void)
{
    return [[[UIDevice currentDevice] systemVersion] integerValue] < 6;
}

@implementation HRViewController

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation
{
    return HRShouldAutorotate(orientation);
}

- (void)didReceiveMemoryWarning
{
    if (!HRSystemUnloadsViews()) [super didReceiveMemoryWarning];
}

@end

@implementation HRNavigationController

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation
{
    return HRShouldAutorotate(orientation);
}

- (void)didReceiveMemoryWarning
{
    if (!HRSystemUnloadsViews()) [super didReceiveMemoryWarning];
}

@end

@implementation HRTabBarController

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation
{
    return HRShouldAutorotate(orientation);
}

- (void)didReceiveMemoryWarning
{
    if (!HRSystemUnloadsViews()) [super didReceiveMemoryWarning];
}

@end
