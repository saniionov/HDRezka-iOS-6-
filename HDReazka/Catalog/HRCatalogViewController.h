#import <UIKit/UIKit.h>
#import "HRViewControllers.h"

@interface HRCatalogViewController : HRViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSMutableArray *movies;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;

- (void)startLoadingProcess;
- (void)loadCatalog;
- (void)resetToHomeScreen;

@end