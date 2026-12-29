#import <UIKit/UIKit.h>

// Базовые контроллеры, выравнивающие поведение iOS 5 с iOS 6:
//
// 1. Поворот. iOS 6 берёт ориентации из Info.plist, а iOS 5 спрашивает
//    shouldAutorotateToInterfaceOrientation:, который по умолчанию разрешает только портрет.
// 2. Память. iOS 5 при нехватке памяти выгружает view невидимых контроллеров
//    (например, карточку фильма и таб-бар под открытым плеером), iOS 6 — нет.

@interface HRViewController : UIViewController
@end

@interface HRNavigationController : UINavigationController
@end

@interface HRTabBarController : UITabBarController
@end
