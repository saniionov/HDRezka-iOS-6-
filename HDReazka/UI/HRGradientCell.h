#import <UIKit/UIKit.h>

// Основа строк с закруглённой градиентной плашкой: меню карточки, кнопки и переключатели настроек.
// Наследник задаёт цвета, кладёт содержимое в plateView и размещает плашку в layoutSubviews.
@interface HRGradientCell : UITableViewCell

@property (nonatomic, strong, readonly) UIView *plateView;

- (void)setPlateTopColor:(UIColor *)topColor bottomColor:(UIColor *)bottomColor;

// Плашка поверх обычной, видна при нажатии. Без этого вызова строка на нажатие не меняется
- (void)setPressedTopColor:(UIColor *)topColor bottomColor:(UIColor *)bottomColor;

- (void)layoutPlateWithFrame:(CGRect)frame;

@end
