#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface HRTheme : NSObject

// Красная скевоморфная кнопка навигации («Обновить»)
+ (UIBarButtonItem *)createGlossyBarButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action;

// Тёмно-графитовая скевоморфная кнопка возврата («Назад»)
+ (UIBarButtonItem *)createGlossyBackButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action;

// Векторная иконка загрузок и кнопка для навигационной панели каталога
+ (UIImage *)createDownloadBarButtonIconWithColor:(UIColor *)iconColor;
+ (UIButton *)createDownloadNavButtonWithTarget:(id)target action:(SEL)action;

// Кастомный заголовок с логотипом "HD Rezka"
+ (UIView *)createLogoTitleView;

// Программные иконки для UITabBar
+ (UIImage *)tabBarIconHome;
+ (UIImage *)tabBarIconFavorites;
+ (UIImage *)tabBarIconHistory;
+ (UIImage *)tabBarIconSettings;

// Значки кнопок «Смотреть» и «Скачать» в карточке
+ (UIImage *)playIconWithColor:(UIColor *)color size:(CGSize)size;
+ (UIImage *)downloadIconWithColor:(UIColor *)color size:(CGSize)size;

@end