#import <UIKit/UIKit.h>
#import "HRViewControllers.h"

@class HRMovie;

@interface HRMovieDetailViewController : HRViewController

@property (nonatomic, strong) HRMovie *movie;

- (id)initWithMovie:(HRMovie *)movie;

@end