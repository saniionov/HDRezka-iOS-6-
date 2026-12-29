#import <UIKit/UIKit.h>

@class HRMovie;

@interface HRMovieCell : UITableViewCell

@property (nonatomic, strong) UIImageView *posterImageView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *descriptionTextLabel;

// Бейдж на постере
@property (nonatomic, strong) UILabel *badgeHDLabel;

- (void)configureWithMovie:(HRMovie *)movie;

@end