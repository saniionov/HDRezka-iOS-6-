#import <Foundation/Foundation.h>

// Русский текст сетевой ошибки. Системный зависит от языка приложения и выходит на английском.
// Для ошибок не из сети возвращает их собственный текст, для nil возвращает nil
extern NSString *HRNetworkErrorText(NSError *error);

// Та же ошибка (домен и код прежние), но localizedDescription на русском
extern NSError *HRNetworkErrorLocalized(NSError *error);
