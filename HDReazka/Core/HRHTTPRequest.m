#import "HRHTTPRequest.h"
#import "HRNetworkError.h"

// Как часто идущая загрузка проверяет, не отменили ли её
static const NSTimeInterval kCancelCheckInterval = 0.1;

@interface HRHTTPRequest () <NSURLConnectionDataDelegate>

@property (atomic, assign, readwrite, getter=isCancelled) BOOL cancelled;
@property (nonatomic, copy) HRHTTPClientCompletionBlock completion;

// Текущая загрузка. Меняются только в потоке, который вызвал loadURLRequest
@property (nonatomic, strong) NSMutableData *receivedData;
@property (nonatomic, strong) NSURLResponse *receivedResponse;
@property (nonatomic, strong) NSError *loadError;
@property (nonatomic, assign) BOOL loadFinished;

@end

@implementation HRHTTPRequest

@synthesize cancelled = _cancelled;
@synthesize completion = _completion;
@synthesize receivedData = _receivedData;
@synthesize receivedResponse = _receivedResponse;
@synthesize loadError = _loadError;
@synthesize loadFinished = _loadFinished;

- (id)initWithCompletion:(HRHTTPClientCompletionBlock)completion
{
    self = [super init];
    if (self) {
        _completion = [completion copy];
    }
    return self;
}

- (void)cancel
{
    self.cancelled = YES;
    // Блок может удерживать экран, поэтому освобождаем его сразу и в главном потоке
    self.completion = nil;
}

- (void)finishWithData:(NSData *)data response:(NSHTTPURLResponse *)response error:(NSError *)error
{
    HRHTTPClientCompletionBlock completion = self.completion;
    self.completion = nil;
    if (completion) completion(data, response, HRNetworkErrorLocalized(error));
}

#pragma mark - Загрузка

- (NSData *)loadURLRequest:(NSURLRequest *)urlRequest
         returningResponse:(NSURLResponse **)outResponse
                     error:(NSError **)outError
{
    if (self.cancelled) return nil;
    
    self.receivedData = [NSMutableData data];
    self.receivedResponse = nil;
    self.loadError = nil;
    self.loadFinished = NO;
    
    NSRunLoop *runLoop = [NSRunLoop currentRunLoop];
    // Запускается сразу, ответы приходят в этот же поток
    NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:urlRequest delegate:self];
    
    while (connection && !self.loadFinished && !self.cancelled) {
        @autoreleasepool {
            BOOL ran = [runLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:kCancelCheckInterval]];
            // Без источников runMode возвращается сразу: не крутим цикл впустую
            if (!ran) [NSThread sleepForTimeInterval:0.01];
        }
    }
    
    NSData *data = self.receivedData;
    NSURLResponse *response = self.receivedResponse;
    NSError *error = self.loadError;
    self.receivedData = nil;
    self.receivedResponse = nil;
    self.loadError = nil;
    
    if (!connection) {
        error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil];
    } else if (!self.loadFinished) {
        // Запрос отменён. Незавершённое соединение иначе продолжало бы удерживать делегата
        [connection cancel];
        return nil;
    }
    
    if (outResponse) *outResponse = response;
    if (outError) *outError = error;
    return error ? nil : data;
}

#pragma mark - NSURLConnectionDataDelegate

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response
{
    self.receivedResponse = response;
    [self.receivedData setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data
{
    [self.receivedData appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection
{
    self.loadFinished = YES;
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error
{
    self.loadError = error;
    self.loadFinished = YES;
}

@end
