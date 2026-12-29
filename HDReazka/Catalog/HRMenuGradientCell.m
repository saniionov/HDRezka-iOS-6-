#import "HRMenuGradientCell.h"
#import <QuartzCore/QuartzCore.h>

@interface HRMenuGradientCell ()

@property (nonatomic, strong) UIView *customBgView;
@property (nonatomic, strong) UIView *customSelView;
@property (nonatomic, strong) CAGradientLayer *normalGlossLayer;
@property (nonatomic, strong) CAGradientLayer *selectedGlossLayer;
@property (nonatomic, strong) UIImageView *arrowImageView;

@end

@implementation HRMenuGradientCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.accessoryType = UITableViewCellAccessoryNone;
        
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.backgroundView = nil;
        self.selectedBackgroundView = nil;
        
        CGFloat screenScale = [UIScreen mainScreen].scale;
        BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
        CGFloat menuFontSize = isPad ? 18.0f : 16.5f;
        
        _customBgView = [[UIView alloc] initWithFrame:self.bounds];
        _customBgView.layer.cornerRadius = 9.0f;
        _customBgView.layer.masksToBounds = YES;
        _customBgView.layer.borderWidth = 0.0f;
        _customBgView.backgroundColor = [UIColor clearColor];
        
        _normalGlossLayer = [CAGradientLayer layer];
        _normalGlossLayer.contentsScale = screenScale;
        _normalGlossLayer.locations = @[@(0.0f), @(1.0f)];
        _normalGlossLayer.colors = @[
                                     (id)[UIColor colorWithRed:0.180f green:0.180f blue:0.190f alpha:1.0f].CGColor,
                                     (id)[UIColor colorWithRed:0.150f green:0.150f blue:0.161f alpha:1.0f].CGColor
                                     ];
        [_customBgView.layer insertSublayer:_normalGlossLayer atIndex:0];
        
        _customSelView = [[UIView alloc] initWithFrame:self.bounds];
        _customSelView.layer.cornerRadius = 9.0f;
        _customSelView.layer.masksToBounds = YES;
        _customSelView.layer.borderWidth = 0.0f;
        _customSelView.backgroundColor = [UIColor clearColor];
        
        _selectedGlossLayer = [CAGradientLayer layer];
        _selectedGlossLayer.contentsScale = screenScale;
        _selectedGlossLayer.locations = @[@(0.0f), @(1.0f)];
        _selectedGlossLayer.colors = @[
                                       (id)[UIColor colorWithRed:0.110f green:0.110f blue:0.120f alpha:1.0f].CGColor,
                                       (id)[UIColor colorWithRed:0.110f green:0.110f blue:0.120f alpha:1.0f].CGColor
                                       ];
        [_customSelView.layer insertSublayer:_selectedGlossLayer atIndex:0];
        
        [self addSubview:_customBgView];
        [self addSubview:_customSelView];
        _customSelView.hidden = YES;
        
        _customTextLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _customTextLabel.backgroundColor = [UIColor clearColor];
        _customTextLabel.font = [UIFont boldSystemFontOfSize:menuFontSize];
        _customTextLabel.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
        _customTextLabel.shadowColor = [UIColor clearColor];
        _customTextLabel.shadowOffset = CGSizeZero;
        [_customBgView addSubview:_customTextLabel];
        
        _customDetailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _customDetailLabel.backgroundColor = [UIColor clearColor];
        _customDetailLabel.font = [UIFont boldSystemFontOfSize:menuFontSize];
        _customDetailLabel.textColor = [UIColor colorWithRed:0.95f green:0.25f blue:0.25f alpha:1.0f];
        _customDetailLabel.shadowColor = [UIColor clearColor];
        _customDetailLabel.shadowOffset = CGSizeZero;
        _customDetailLabel.textAlignment = NSTextAlignmentRight;
        [_customBgView addSubview:_customDetailLabel];
        
        _arrowImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _arrowImageView.contentMode = UIViewContentModeCenter;
        _arrowImageView.image = [self drawDisclosureIndicator];
        [_customBgView addSubview:_arrowImageView];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated
{
    [super setHighlighted:highlighted animated:animated];
    self.customSelView.hidden = !highlighted;
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    [super setSelected:selected animated:animated];
    self.customSelView.hidden = !selected;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    
    CGRect btnFrame;
    if (isPad) {
        CGFloat pad = 28.0f;
        CGFloat posterW = 250.0f;
        CGFloat columnGap = 20.0f;
        
        CGFloat rightX = pad + posterW + columnGap;
        CGFloat rightW = self.bounds.size.width - rightX - pad;
        btnFrame = CGRectMake(rightX, 0.0f, rightW, self.bounds.size.height);
    } else {
        CGFloat sideMargin = 10.0f;
        btnFrame = CGRectMake(sideMargin,
                              0.0f,
                              self.bounds.size.width - (sideMargin * 2.0f),
                              self.bounds.size.height);
    }
    
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.customBgView.frame = btnFrame;
    self.customSelView.frame = btnFrame;
    self.normalGlossLayer.frame = self.customBgView.bounds;
    self.selectedGlossLayer.frame = self.customSelView.bounds;
    [CATransaction commit];
    
    CGFloat w = btnFrame.size.width;
    CGFloat h = btnFrame.size.height;
    CGFloat innerPad = isPad ? 16.0f : 12.0f;
    
    CGFloat arrowW = isPad ? 12.0f : 10.0f;
    CGFloat arrowH = isPad ? 16.0f : 14.0f;
    CGFloat arrowX = w - innerPad - arrowW;
    self.arrowImageView.frame = CGRectMake(arrowX, floorf((h - arrowH) / 2.0f), arrowW, arrowH);
    
    CGSize titleSize = [self.customTextLabel.text sizeWithFont:self.customTextLabel.font];
    CGFloat titleW = ceilf(titleSize.width);
    self.customTextLabel.frame = CGRectMake(innerPad, 0.0f, titleW, h);
    
    CGFloat detailX = innerPad + titleW + 8.0f;
    CGFloat detailW = arrowX - 6.0f - detailX;
    if (detailW < 0.0f) detailW = 0.0f;
    self.customDetailLabel.frame = CGRectMake(detailX, 0.0f, detailW, h);
}

- (UIImage *)drawDisclosureIndicator
{
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGSize size = CGSizeMake(isPad ? 12.0f : 10.0f, isPad ? 16.0f : 14.0f);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0f);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(2.0f, 2.0f)];
    [path addLineToPoint:CGPointMake(size.width - 3.0f, size.height / 2.0f)];
    [path addLineToPoint:CGPointMake(2.0f, size.height - 2.0f)];
    path.lineWidth = 2.0f;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithWhite:0.55f alpha:1.0f] setStroke];
    [path stroke];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@end
