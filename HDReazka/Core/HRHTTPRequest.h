#import <Foundation/Foundation.h>

typedef void (^HRHTTPClientCompletionBlock)(NSData *data, NSHTTPURLResponse *response, NSError *error);

// Один запрос HRHTTPClient, который можно прекратить: и ждущий в очереди, и уже идущий
@interface HRHTTPRequest : NSObject

@property (atomic, assign, readonly, getter=isCancelled) BOOL cancelled;

// Только из главного потока. Ответ после отмены не приходит, completion не вызывается
- (void)cancel;

#pragma mark - Для HRHTTPClient

- (id)initWithCompletion:(HRHTTPClientCompletionBlock)completion;

// Загружает данные, занимая текущий (фоновый) поток до ответа, ошибки или отмены.
// После отмены возвращает nil без ошибки
- (NSData *)loadURLRequest:(NSURLRequest *)urlRequest
         returningResponse:(NSURLResponse **)outResponse
                     error:(NSError **)outError;

// Только из главного потока. Вызывает completion один раз, если запрос не отменён
- (void)finishWithData:(NSData *)data response:(NSHTTPURLResponse *)response error:(NSError *)error;

@end
