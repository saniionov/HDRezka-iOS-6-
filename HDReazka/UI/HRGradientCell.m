#import "HRGradientCell.h"
#import <QuartzCore/QuartzCore.h>

static UIView *HRRoundedPlate(CGRect frame)
{
    UIView *view = [[UIView alloc] initWithFrame:frame];
    view.layer.cornerRadius = 9.0f;
    view.layer.masksToBounds = YES;
    view.layer.borderWidth = 0.0f;
    view.backgroundColor = [UIColor clearColor];
    return view;
}

static CAGradientLayer *HRVerticalGradient(void)
{
    CAGradientLayer *layer = [CAGradientLayer layer];
    layer.contentsScale = [UIScreen mainScreen].scale;
    layer.locations = @[@(0.0f), @(1.0f)];
    return layer;
}

@interface HRGradientCell ()

@property (nonatomic, strong) CAGradientLayer *plateLayer;
@property (nonatomic, strong) UIView *pressedView;
@property (nonatomic, strong) CAGradientLayer *pressedLayer;

@end

@implementation HRGradientCell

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
        
        _plateView = HRRoundedPlate(self.bounds);
        _plateLayer = HRVerticalGradient();
        [_plateView.layer insertSublayer:_plateLayer atIndex:0];
        [self addSubview:_plateView];
    }
    return self;
}

- (void)setPlateTopColor:(UIColor *)topColor bottomColor:(UIColor *)bottomColor
{
    self.plateLayer.colors = @[(id)topColor.CGColor, (id)bottomColor.CGColor];
}

- (void)setPressedTopColor:(UIColor *)topColor bottomColor:(UIColor *)bottomColor
{
    if (!self.pressedView) {
        self.pressedView = HRRoundedPlate(self.bounds);
        self.pressedLayer = HRVerticalGradient();
        [self.pressedView.layer insertSublayer:self.pressedLayer atIndex:0];
        self.pressedView.hidden = YES;
        [self addSubview:self.pressedView];
    }
    self.pressedLayer.colors = @[(id)topColor.CGColor, (id)bottomColor.CGColor];
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated
{
    [super setHighlighted:highlighted animated:animated];
    self.pressedView.hidden = !highlighted;
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    [super setSelected:selected animated:animated];
    self.pressedView.hidden = !selected;
}

- (void)layoutPlateWithFrame:(CGRect)frame
{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.plateView.frame = frame;
    self.pressedView.frame = frame;
    self.plateLayer.frame = self.plateView.bounds;
    self.pressedLayer.frame = self.plateView.bounds;
    [CATransaction commit];
}

@end
