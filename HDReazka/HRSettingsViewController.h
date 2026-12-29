#import <UIKit/UIKit.h>
#import "HRViewControllers.h"

@interface HRSettingsViewController : HRViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>

@property (nonatomic, strong) UITableView *tableView;

@end