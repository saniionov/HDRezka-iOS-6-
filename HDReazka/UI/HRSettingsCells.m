#import "HRSettingsCells.h"

#pragma mark - Фон сгруппированных строк

@implementation HRGroupedCellBackgroundView

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}

- (void)setPosition:(HRGroupCellPosition)position
{
    if (_position != position) {
        _position = position;
        [self setNeedsDisplay];
    }
}

- (void)drawRect:(CGRect)rect
{
    [super drawRect:rect];
    
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextClearRect(context, rect);
    
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 0 || bounds.size.height <= 0) return;
    
    CGFloat radius = 9.0f;
    UIRectCorner corners = 0;
    
    switch (self.position) {
        case HRGroupCellPositionSingle:
            corners = UIRectCornerAllCorners;
            break;
        case HRGroupCellPositionTop:
            corners = UIRectCornerTopLeft | UIRectCornerTopRight;
            break;
        case HRGroupCellPositionBottom:
            corners = UIRectCornerBottomLeft | UIRectCornerBottomRight;
            break;
        case HRGroupCellPositionMiddle:
        default:
            corners = 0;
            break;
    }
    
    UIBezierPath *path = nil;
    if (corners != 0) {
        path = [UIBezierPath bezierPathWithRoundedRect:bounds byRoundingCorners:corners cornerRadii:CGSizeMake(radius, radius)];
    } else {
        path = [UIBezierPath bezierPathWithRect:bounds];
    }
    
    UIColor *fillColor = self.isSelectedBackground ?
    [UIColor colorWithRed:0.20f green:0.20f blue:0.20f alpha:1.0f] :
    [UIColor colorWithRed:0.14f green:0.14f blue:0.14f alpha:1.0f];
    
    [fillColor setFill];
    [path fill];
    
    if (self.position == HRGroupCellPositionTop || self.position == HRGroupCellPositionMiddle) {
        UIBezierPath *line = [UIBezierPath bezierPath];
        CGFloat lineY = bounds.size.height - 1.0f;
        [line moveToPoint:CGPointMake(16.0f, lineY)];
        [line addLineToPoint:CGPointMake(bounds.size.width, lineY)];
        line.lineWidth = 1.0f;
        [[UIColor colorWithWhite:0.40f alpha:1.0f] setStroke];
        [line stroke];
    }
}

@end

#pragma mark - Красная кнопка

@implementation HRSettingsMenuButtonCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _topInset = 4.0f;
        _bottomInset = 4.0f;
        
        [self setPlateTopColor:[UIColor colorWithRed:0.55f green:0.08f blue:0.10f alpha:1.0f]
                   bottomColor:[UIColor colorWithRed:0.38f green:0.04f blue:0.06f alpha:1.0f]];
        [self setPressedTopColor:[UIColor colorWithRed:0.28f green:0.03f blue:0.04f alpha:1.0f]
                     bottomColor:[UIColor colorWithRed:0.22f green:0.02f blue:0.03f alpha:1.0f]];
        
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.font = [UIFont boldSystemFontOfSize:15.0f];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.shadowColor = [UIColor clearColor];
        _titleLabel.shadowOffset = CGSizeZero;
        [self.plateView addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat totalW = self.bounds.size.width;
    
    CGFloat btnW = isPad ? 300.0f : floorf(totalW * 0.68f);
    if (btnW > totalW - 28.0f) {
        btnW = totalW - 28.0f;
    }
    CGFloat btnX = floorf((totalW - btnW) / 2.0f);
    
    CGFloat btnY = self.topInset;
    CGFloat btnH = self.bounds.size.height - self.topInset - self.bottomInset;
    if (btnH < 36.0f) {
        btnH = 36.0f;
    }
    
    CGRect btnFrame = CGRectMake(btnX, btnY, btnW, btnH);
    
    [self layoutPlateWithFrame:btnFrame];
    
    self.titleLabel.frame = self.plateView.bounds;
}

@end

#pragma mark - Строка с переключателем

@interface HRSettingsSwitchCell ()

@property (nonatomic, strong) UISwitch *switchControl;

@end

@implementation HRSettingsSwitchCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        [self setPlateTopColor:[UIColor colorWithRed:0.180f green:0.180f blue:0.190f alpha:1.0f]
                   bottomColor:[UIColor colorWithRed:0.150f green:0.150f blue:0.161f alpha:1.0f]];
        
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.font = [UIFont boldSystemFontOfSize:16.0f];
        _titleLabel.textColor = [UIColor colorWithWhite:0.95f alpha:1.0f];
        [self.plateView addSubview:_titleLabel];
    }
    return self;
}

- (void)attachSwitch:(UISwitch *)sw title:(NSString *)title
{
    self.titleLabel.text = title;
    
    // Прежний переключатель мог уже перейти в другую ячейку: оттуда его убирать нельзя
    if (self.switchControl != sw && self.switchControl.superview == self.plateView) {
        [self.switchControl removeFromSuperview];
    }
    self.switchControl = sw;
    
    if (sw && sw.superview != self.plateView) {
        [sw removeFromSuperview];
        [self.plateView addSubview:sw];
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat totalW = self.bounds.size.width;
    
    CGFloat sideMargin = isPad ? 30.0f : 10.0f;
    CGFloat verticalMargin = 3.0f;
    
    CGRect frame = CGRectMake(sideMargin,
                              verticalMargin,
                              totalW - (sideMargin * 2.0f),
                              self.bounds.size.height - (verticalMargin * 2.0f));
    
    [self layoutPlateWithFrame:frame];
    
    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;
    CGFloat innerPad = isPad ? 16.0f : 12.0f;
    
    if (self.switchControl) {
        CGSize swSize = self.switchControl.bounds.size;
        CGFloat swX = w - innerPad - swSize.width;
        CGFloat swY = floorf((h - swSize.height) / 2.0f);
        self.switchControl.frame = CGRectMake(swX, swY, swSize.width, swSize.height);
        
        self.titleLabel.frame = CGRectMake(innerPad, 0.0f, swX - innerPad - 8.0f, h);
    } else {
        self.titleLabel.frame = CGRectMake(innerPad, 0.0f, w - (innerPad * 2.0f), h);
    }
}

@end
