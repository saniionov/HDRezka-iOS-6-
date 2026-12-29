#import <SenTestingKit/SenTestingKit.h>
#import "HRHTTPClient.h"
#import "HRNetworkError.h"

// Отвечает вместо сервера на запросы к hr-test.invalid, сеть не нужна:
// /ok отвечает сразу, /missing кодом 404, /fail возвращает ошибку, /slow не отвечает никогда
static NSString * const kHRTestHost = @"hr-test.invalid";
static NSInteger volatile HRTestStartedCount = 0;
static NSString *HRTestLastCookie = nil;

@interface HRTestURLProtocol : NSURLProtocol
@end

@implementation HRTestURLProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request
{
    return [[[request URL] host] isEqualToString:kHRTestHost];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request
{
    return request;
}

- (void)startLoading
{
    HRTestStartedCount++;
    HRTestLastCookie = [[[self request] valueForHTTPHeaderField:@"Cookie"] copy];
    NSURL *url = [[self request] URL];
    NSString *path = [url path];
    
    if ([path isEqualToString:@"/slow"]) return;
    if ([path isEqualToString:@"/fail"]) {
        [[self client] URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]];
        return;
    }
    
    NSInteger status = [path isEqualToString:@"/missing"] ? 404 : 200;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{}];
    [[self client] URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    // Ответ двумя частями: они должны склеиться
    [[self client] URLProtocol:self didLoadData:[@"hello " dataUsingEncoding:NSUTF8StringEncoding]];
    [[self client] URLProtocol:self didLoadData:[[[self request] HTTPMethod] dataUsingEncoding:NSUTF8StringEncoding]];
    [[self client] URLProtocolDidFinishLoading:self];
}

- (void)stopLoading
{
}

@end

@interface HRHTTPRequestTests : SenTestCase
{
    HRHTTPClient *_client;
}
@end

@implementation HRHTTPRequestTests

- (void)setUp
{
    [super setUp];
    [NSURLProtocol registerClass:[HRTestURLProtocol class]];
    HRTestStartedCount = 0;
    HRTestLastCookie = nil;
    
    // Отдельный клиент со своей очередью: запросы самого приложения и его настройки не затрагиваются
    _client = [[HRHTTPClient alloc] init];
    _client.authMode = HRAuthModePersonal;
    _client.baseURLString = [@"http://" stringByAppendingString:kHRTestHost];
}

- (void)tearDown
{
    [NSURLProtocol unregisterClass:[HRTestURLProtocol class]];
    _client = nil;
    [super tearDown];
}

// Ждёт условие, не блокируя главный поток: в него приходят ответы
- (BOOL)waitUntil:(BOOL (^)(void))condition timeout:(NSTimeInterval)timeout
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        [NSThread sleepForTimeInterval:0.002];
    }
    return condition();
}

- (void)testResponseIsDelivered
{
    __block NSInteger calls = 0;
    __block NSString *text = nil;
    __block NSInteger status = 0;
    __block BOOL onMainThread = NO;
    [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        calls++;
        text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        status = [response statusCode];
        onMainThread = [NSThread isMainThread];
    }];
    
    STAssertTrue([self waitUntil:^BOOL{ return calls > 0; } timeout:5.0], @"Ответ не пришёл");
    STAssertEqualObjects(text, @"hello GET", nil);
    STAssertEquals(status, (NSInteger)200, nil);
    STAssertTrue(onMainThread, nil);
}

- (void)testErrorCodePageIsDelivered
{
    __block NSInteger status = 0;
    __block NSUInteger length = 0;
    [_client POST:@"/missing" parameters:@{ @"id": @1 } completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        length = [data length];
        status = [response statusCode];
    }];
    
    STAssertTrue([self waitUntil:^BOOL{ return status != 0; } timeout:5.0], @"Ответ не пришёл");
    STAssertEquals(status, (NSInteger)404, nil);
    STAssertEquals(length, (NSUInteger)10, nil);
}

- (void)testNetworkErrorIsDelivered
{
    __block BOOL called = NO;
    __block NSError *receivedError = nil;
    __block NSData *receivedData = nil;
    [_client GET:@"/fail" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        called = YES;
        receivedError = error;
        receivedData = data;
    }];
    
    STAssertTrue([self waitUntil:^BOOL{ return called; } timeout:5.0], @"Ошибка не пришла");
    STAssertEquals([receivedError code], (NSInteger)NSURLErrorTimedOut, nil);
    STAssertNil(receivedData, nil);
    STAssertEqualObjects([receivedError localizedDescription], @"Сервер не ответил вовремя.", nil);
}

- (void)testErrorTexts
{
    NSError *offline = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
    STAssertEqualObjects(HRNetworkErrorText(offline), @"Нет подключения к интернету.", nil);
    
    NSError *unknown = [NSError errorWithDomain:NSURLErrorDomain code:-9999 userInfo:nil];
    STAssertEqualObjects(HRNetworkErrorText(unknown), @"Не удалось связаться с сервером (код -9999).", nil);
    
    // Ошибки самого приложения уже на русском и не меняются
    NSError *own = [NSError errorWithDomain:@"HRStreamResolver" code:-1009 userInfo:@{ NSLocalizedDescriptionKey: @"Свой текст" }];
    STAssertEqualObjects([HRNetworkErrorLocalized(own) localizedDescription], @"Свой текст", nil);
    STAssertNil(HRNetworkErrorText(nil), nil);
    STAssertNil(HRNetworkErrorLocalized(nil), nil);
}

// Главное: после отмены идущего запроса следующий начинается сразу, а не через 15 секунд
- (void)testCancelledRunningRequestFreesQueue
{
    __block BOOL slowCalled = NO;
    __block BOOL nextCalled = NO;
    HRHTTPRequest *slow = [_client GET:@"/slow" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        slowCalled = YES;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return HRTestStartedCount == 1; } timeout:5.0], @"Запрос не начался");
    
    [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        nextCalled = YES;
    }];
    STAssertFalse([self waitUntil:^BOOL{ return nextCalled; } timeout:0.5], @"Очередь должна быть занята");
    
    [slow cancel];
    STAssertTrue([self waitUntil:^BOOL{ return nextCalled; } timeout:3.0], @"Очередь не освободилась");
    STAssertTrue(slow.isCancelled, nil);
    STAssertFalse(slowCalled, nil);
}

- (void)testCancelledWaitingRequestIsNotSent
{
    __block BOOL waitingCalled = NO;
    __block BOOL lastCalled = NO;
    HRHTTPRequest *slow = [_client GET:@"/slow" parameters:nil completion:nil];
    HRHTTPRequest *waiting = [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        waitingCalled = YES;
    }];
    [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        lastCalled = YES;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return HRTestStartedCount == 1; } timeout:5.0], @"Запрос не начался");
    
    [waiting cancel];
    [slow cancel];
    STAssertTrue([self waitUntil:^BOOL{ return lastCalled; } timeout:3.0], @"Последний запрос не выполнен");
    STAssertFalse(waitingCalled, nil);
    STAssertEquals((NSInteger)HRTestStartedCount, (NSInteger)2, @"Отменённый запрос не должен отправляться");
}

// Запрос для загрузок не держит экран, и наоборот
- (void)testBackgroundQueueIsIndependent
{
    __block BOOL screenCalled = NO;
    __block BOOL backgroundCalled = NO;
    HRHTTPRequest *slowBackground = [_client backgroundPOST:@"/slow" parameters:@{} completion:nil];
    [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        screenCalled = YES;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return screenCalled; } timeout:3.0], @"Экран ждёт загрузку");
    [slowBackground cancel];
    
    HRHTTPRequest *slowScreen = [_client GET:@"/slow" parameters:nil completion:nil];
    [_client backgroundPOST:@"/ok" parameters:@{} completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        backgroundCalled = YES;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return backgroundCalled; } timeout:3.0], @"Загрузка ждёт экран");
    [slowScreen cancel];
}

// Cookies могли появиться, пока запрос ждал в очереди: например, после входа
- (void)testWaitingRequestUsesFreshCookies
{
    __block BOOL called = NO;
    HRHTTPRequest *slow = [_client GET:@"/slow" parameters:nil completion:nil];
    [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        called = YES;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return HRTestStartedCount == 1; } timeout:5.0], @"Запрос не начался");
    
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{
                            NSHTTPCookieName: @"hr_test",
                            NSHTTPCookieValue: @"fresh",
                            NSHTTPCookieDomain: kHRTestHost,
                            NSHTTPCookiePath: @"/"
                            }];
    [storage setCookie:cookie];
    [slow cancel];
    BOOL finished = [self waitUntil:^BOOL{ return called; } timeout:3.0];
    [storage deleteCookie:cookie];
    
    STAssertTrue(finished, @"Ответ не пришёл");
    STAssertTrue([HRTestLastCookie rangeOfString:@"hr_test=fresh"].location != NSNotFound, @"Отправлены старые cookies: %@", HRTestLastCookie);
}

// Ответ уже загружен, но экран ещё не успел его получить
- (void)testCancelBeforeDeliveryDropsResponse
{
    __block BOOL called = NO;
    HRHTTPRequest *request = [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        called = YES;
    }];
    // Главный поток занят, поэтому ответ ждёт своей очереди
    [NSThread sleepForTimeInterval:0.5];
    [request cancel];
    STAssertFalse([self waitUntil:^BOOL{ return called; } timeout:0.5], nil);
}

- (void)testCancelAfterResponseIsHarmless
{
    __block NSInteger calls = 0;
    HRHTTPRequest *request = [_client GET:@"/ok" parameters:nil completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        calls++;
    }];
    STAssertTrue([self waitUntil:^BOOL{ return calls > 0; } timeout:5.0], @"Ответ не пришёл");
    [request cancel];
    [self waitUntil:^BOOL{ return NO; } timeout:0.2];
    STAssertEquals(calls, (NSInteger)1, nil);
}

@end
