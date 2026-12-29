#import <Foundation/Foundation.h>
#import "HRHTTPRequest.h"

#define kHRPublicUserAgent @"Mozilla/5.0 (iPhone; CPU iPhone OS 6_1_3 like Mac OS X) AppleWebKit/536.26 (KHTML, like Gecko) Version/6.0 Mobile/10B326 Safari/8536.25"

extern NSString * const kHRPersonalBaseURLKey;
extern NSString * const kHRPublicBaseURLKey;
extern NSString * const kHRUseAnubisSolverKey;

typedef NS_ENUM(NSInteger, HRAuthMode) {
    HRAuthModePersonal = 0,
    HRAuthModePublic = 1
};

// Разбор страницы. Выполняется в фоновом потоке, поэтому не должен трогать экраны и общие объекты
typedef id (^HRHTMLParserBlock)(NSString *html);
typedef void (^HRHTTPParsedCompletionBlock)(id parsed, NSData *data, NSHTTPURLResponse *response, NSError *error);

@interface HRHTTPClient : NSObject

@property (nonatomic, assign) HRAuthMode authMode;
@property (nonatomic, copy) NSString *baseURLString;
@property (nonatomic, copy) NSString *customUserAgent;

+ (instancetype)sharedClient;

- (void)switchToMode:(HRAuthMode)mode newBaseURL:(NSString *)newBaseURL;
- (void)updatePublicUserAgent:(NSString *)userAgent;
- (void)purgeRezkaCookies;

// Единая проверка сессионных cookies и авторизация
- (BOOL)hasSessionCookies; // есть любая сессия на текущем зеркале, в том числе без входа
- (BOOL)isLoggedIn;        // на текущем зеркале выполнен вход в аккаунт
- (void)loginWithUsername:(NSString *)username
                 password:(NSString *)password
               completion:(void (^)(BOOL success, NSError *error))completion;

// Удаляет логин, пароль и cookies зеркала. Полный сброс приложения: HRApplicationReset
- (void)performAuthReset;

// Возвращают запрос, который можно отменить. Удерживать его не обязательно
- (HRHTTPRequest *)GET:(NSString *)path
 parameters:(NSDictionary *)parameters
 completion:(HRHTTPClientCompletionBlock)completion;

// Страница, разобранная в фоне. completion вызывается в главном потоке.
// parsed равен nil при ошибке сети, коде ответа от 400 и неизвестной кодировке
- (HRHTTPRequest *)GET:(NSString *)path
            htmlParser:(HRHTMLParserBlock)parser
            completion:(HRHTTPParsedCompletionBlock)completion;

- (HRHTTPRequest *)POST:(NSString *)path
  parameters:(NSDictionary *)parameters
  completion:(HRHTTPClientCompletionBlock)completion;

// Отдельная очередь: не задерживает каталог и карточки и не ждёт их
- (HRHTTPRequest *)backgroundPOST:(NSString *)path
                       parameters:(NSDictionary *)parameters
                       completion:(HRHTTPClientCompletionBlock)completion;

@end