#import "HRGradientCell.h"

typedef NS_ENUM(NSInteger, HRGroupCellPosition) {
    HRGroupCellPositionSingle,
    HRGroupCellPositionTop,
    HRGroupCellPositionMiddle,
    HRGroupCellPositionBottom
};

// Фон строк, собранных в группу: поля ввода и выбор качества
@interface HRGroupedCellBackgroundView : UIView

@property (nonatomic, assign) HRGroupCellPosition position;
@property (nonatomic, assign) BOOL isSelectedBackground;

@end

// Красная кнопка по центру
@interface HRSettingsMenuButtonCell : HRGradientCell

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) CGFloat topInset;
@property (nonatomic, assign) CGFloat bottomInset;

@end

// Строка с переключателем
@interface HRSettingsSwitchCell : HRGradientCell

@property (nonatomic, strong) UILabel *titleLabel;

- (void)attachSwitch:(UISwitch *)sw title:(NSString *)title;

@end
