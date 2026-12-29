#import <UIKit/UIKit.h>

// Строка меню в карточке: название слева, выбранное значение и стрелка справа
@interface HRMenuGradientCell : UITableViewCell

@property (nonatomic, strong) UILabel *customTextLabel;
@property (nonatomic, strong) UILabel *customDetailLabel;

@end
