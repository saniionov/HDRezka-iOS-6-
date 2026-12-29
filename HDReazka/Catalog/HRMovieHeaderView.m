#import "HRMovieHeaderView.h"
#import "HRTheme.h"
#import <QuartzCore/QuartzCore.h>

@interface HRMovieHeaderView ()

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *descriptionContainer;
@property (nonatomic, strong) UITextView *descriptionTextView;

@end

@implementation HRMovieHeaderView

- (id)initWithWidth:(CGFloat)width title:(NSString *)title descriptionText:(NSString *)descriptionText
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat posterW = isPad ? 250.0f : 110.0f;
    CGFloat posterH = isPad ? 365.0f : 160.0f;
    CGFloat pad = isPad ? 28.0f : 12.0f;
    CGFloat favBtnH = isPad ? 42.0f : 30.0f;
    CGFloat actionBtnH = 50.0f;
    CGFloat actionGap = 10.0f;
    
    CGFloat textLeft = pad + posterW + (isPad ? 20.0f : 10.0f);
    CGFloat textWidth = width - textLeft - pad;
    CGFloat titleH = isPad ? 68.0f : 42.0f;
    
    CGFloat descY = pad + titleH + (isPad ? 10.0f : 4.0f);
    CGFloat descBottom = isPad ? (pad + posterH) : (pad + posterH + 10.0f + favBtnH);
    CGFloat descH = descBottom - descY;
    
    if (descH < 100.0f) descH = 100.0f;
    
    CGFloat headerH = descY + descH + (isPad ? 6.0f : 12.0f);
    
    self = [super initWithFrame:CGRectMake(0.0f, 0.0f, width, headerH)];
    if (self) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.backgroundColor = [UIColor clearColor];
        
        _posterImageView = [[UIImageView alloc] initWithFrame:CGRectMake(pad, pad, posterW, posterH)];
        _posterImageView.contentMode = UIViewContentModeScaleAspectFill;
        _posterImageView.clipsToBounds = YES;
        _posterImageView.backgroundColor = [UIColor colorWithWhite:0.15f alpha:1.0f];
        _posterImageView.layer.cornerRadius = isPad ? 8.0f : 3.0f;
        
        _favoriteButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _favoriteButton.frame = CGRectMake(pad, pad + posterH + 10.0f, posterW, favBtnH);
        _favoriteButton.backgroundColor = [UIColor colorWithRed:0.18 green:0.18 blue:0.18 alpha:1.0];
        _favoriteButton.layer.cornerRadius = isPad ? 8.0f : 5.0f;
        _favoriteButton.layer.borderWidth = 0.0f;
        _favoriteButton.titleLabel.font = [UIFont boldSystemFontOfSize:(isPad ? 15.0f : 12.0f)];
        
        if (isPad) {
            CGFloat actionTopGap = 20.0f;
            CGFloat playY = pad + posterH + 10.0f + favBtnH + actionTopGap;
            _playButton = [UIButton buttonWithType:UIButtonTypeCustom];
            _playButton.frame = CGRectMake(pad, playY, posterW, actionBtnH);
            _playButton.backgroundColor = [UIColor colorWithRed:0.449f green:0.030f blue:0.047f alpha:1.0f];
            _playButton.layer.cornerRadius = 12.0f;
            _playButton.layer.masksToBounds = YES;
            _playButton.titleLabel.font = [UIFont boldSystemFontOfSize:16.0f];
            [_playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [_playButton setImage:[HRTheme playIconWithColor:[UIColor whiteColor] size:CGSizeMake(20.0f, 20.0f)] forState:UIControlStateNormal];
            _playButton.imageEdgeInsets = UIEdgeInsetsMake(0, -8, 0, 8);
        
            CGFloat dlY = playY + actionBtnH + actionGap;
            _downloadButton = [UIButton buttonWithType:UIButtonTypeCustom];
            _downloadButton.frame = CGRectMake(pad, dlY, posterW, actionBtnH);
            _downloadButton.backgroundColor = [UIColor colorWithRed:0.150f green:0.150f blue:0.161f alpha:1.0f];
            _downloadButton.layer.cornerRadius = 12.0f;
            _downloadButton.layer.masksToBounds = YES;
            _downloadButton.titleLabel.font = [UIFont boldSystemFontOfSize:16.0f];
            [_downloadButton setTitleColor:[UIColor colorWithWhite:0.92f alpha:1.0f] forState:UIControlStateNormal];
            [_downloadButton setTitle:@"Скачать / Плейлист" forState:UIControlStateNormal];
            [_downloadButton setImage:[HRTheme downloadIconWithColor:[UIColor colorWithWhite:0.92f alpha:1.0f] size:CGSizeMake(20.0f, 20.0f)] forState:UIControlStateNormal];
            _downloadButton.imageEdgeInsets = UIEdgeInsetsMake(0, -8, 0, 8);
        }
        
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(textLeft, pad, textWidth, titleH)];
        _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _titleLabel.font = [UIFont boldSystemFontOfSize:(isPad ? 25.0f : 15.0f)];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.numberOfLines = 2;
        _titleLabel.text = title;
        
        [self addSubview:_posterImageView];
        [self addSubview:_favoriteButton];
        if (isPad) {
            [self addSubview:_playButton];
            [self addSubview:_downloadButton];
        }
        [self addSubview:_titleLabel];
        
        _descriptionContainer = [[UIView alloc] initWithFrame:CGRectMake(textLeft, descY, textWidth, descH)];
        _descriptionContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _descriptionContainer.layer.cornerRadius = isPad ? 8.0f : 6.0f;
        _descriptionContainer.layer.masksToBounds = YES;
        _descriptionContainer.backgroundColor = [UIColor colorWithRed:0.10f green:0.10f blue:0.11f alpha:0.95f];
        
        CGFloat screenScale = [UIScreen mainScreen].scale;
        _descriptionContainer.layer.borderWidth = (screenScale >= 2.0f) ? 0.5f : 1.0f;
        _descriptionContainer.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.10f].CGColor;
        
        CGFloat innerPadX = isPad ? 12.0f : 6.0f;
        CGFloat safeTextW = (textWidth - (innerPadX * 2.0f) > 0.0f) ? (textWidth - (innerPadX * 2.0f)) : textWidth;
        CGRect textFrame = CGRectMake(innerPadX, 0.0f, safeTextW, descH);
        
        _descriptionTextView = [[UITextView alloc] initWithFrame:textFrame];
        _descriptionTextView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _descriptionTextView.backgroundColor = [UIColor clearColor];
        _descriptionTextView.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
        _descriptionTextView.font = [UIFont systemFontOfSize:(isPad ? 17.0f : 12.0f)];
        _descriptionTextView.editable = NO;
        _descriptionTextView.scrollEnabled = YES;
        _descriptionTextView.alwaysBounceVertical = NO;
        _descriptionTextView.alwaysBounceHorizontal = NO;
        _descriptionTextView.showsHorizontalScrollIndicator = NO;
        _descriptionTextView.showsVerticalScrollIndicator = YES;
        _descriptionTextView.contentInset = UIEdgeInsetsMake(isPad ? 10.0f : 6.0f, 0.0f, isPad ? 10.0f : 6.0f, 0.0f);
        _descriptionTextView.text = ([descriptionText length] > 0) ? descriptionText : @"Загрузка описания...";
        
        [_descriptionContainer addSubview:_descriptionTextView];
        [self addSubview:_descriptionContainer];
    }
    return self;
}

#pragma mark - Состояние

- (NSString *)descriptionText
{
    return self.descriptionTextView.text;
}

- (void)showDescriptionText:(NSString *)text
{
    self.descriptionTextView.text = ([text length] > 0) ? text : @"Описание отсутствует.";
    [self.descriptionTextView setContentOffset:CGPointZero animated:NO];
}

- (void)setStreamReady:(BOOL)ready
{
    [self.playButton setTitle:(ready ? @"Смотреть онлайн" : @"Загрузка потока...") forState:UIControlStateNormal];
}

- (void)setFavorite:(BOOL)favorite
{
    if (favorite) {
        [self.favoriteButton setTitle:@"★ В избранном" forState:UIControlStateNormal];
        [self.favoriteButton setTitleColor:[UIColor colorWithRed:0.90 green:0.18 blue:0.18 alpha:1.0] forState:UIControlStateNormal];
    } else {
        [self.favoriteButton setTitle:@"☆ В избранное" forState:UIControlStateNormal];
        [self.favoriteButton setTitleColor:[UIColor colorWithWhite:0.75 alpha:1.0] forState:UIControlStateNormal];
    }
}

#pragma mark - Касания

// На iPad кнопки выступают за нижний край шапки, без этого метода они не нажимаются
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    for (UIView *subview in [self.subviews reverseObjectEnumerator]) {
        if (subview.userInteractionEnabled && !subview.hidden && subview.alpha > 0.01f) {
            CGPoint subPoint = [subview convertPoint:point fromView:self];
            if (CGRectContainsPoint(subview.bounds, subPoint)) {
                UIView *hit = [subview hitTest:subPoint withEvent:event];
                if (hit) return hit;
            }
        }
    }
    return [super hitTest:point withEvent:event];
}

@end
