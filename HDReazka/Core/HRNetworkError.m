#import "HRNetworkError.h"

static BOOL HRIsNetworkError(NSError *error)
{
    return [error.domain isEqualToString:NSURLErrorDomain] || [error.domain isEqualToString:@"kCFErrorDomainCFNetwork"];
}

NSString *HRNetworkErrorText(NSError *error)
{
    if (!error) return nil;
    if (!HRIsNetworkError(error)) return [error localizedDescription];
    
    switch (error.code) {
        case NSURLErrorNotConnectedToInternet:
            return @"Нет подключения к интернету.";
        case NSURLErrorTimedOut:
            return @"Сервер не ответил вовремя.";
        case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed:
            return @"Сервер не найден. Проверьте адрес зеркала и подключение к интернету.";
        case NSURLErrorCannotConnectToHost:
            return @"Не удалось подключиться к серверу.";
        case NSURLErrorNetworkConnectionLost:
            return @"Соединение с сервером прервано.";
        case NSURLErrorBadURL:
        case NSURLErrorUnsupportedURL:
            return @"Неверный адрес.";
        case NSURLErrorHTTPTooManyRedirects:
        case NSURLErrorRedirectToNonExistentLocation:
            return @"Сервер неправильно перенаправляет запрос.";
        case NSURLErrorBadServerResponse:
        case NSURLErrorZeroByteResource:
        case NSURLErrorCannotDecodeRawData:
        case NSURLErrorCannotDecodeContentData:
        case NSURLErrorCannotParseResponse:
            return @"Сервер прислал некорректный ответ.";
        case NSURLErrorSecureConnectionFailed:
        case NSURLErrorServerCertificateHasBadDate:
        case NSURLErrorServerCertificateUntrusted:
        case NSURLErrorServerCertificateHasUnknownRoot:
        case NSURLErrorServerCertificateNotYetValid:
        case NSURLErrorClientCertificateRejected:
            return @"Не удалось установить защищённое соединение. Проверьте дату и время на устройстве.";
        case NSURLErrorInternationalRoamingOff:
            return @"Передача данных в роуминге выключена.";
        case NSURLErrorCallIsActive:
            return @"Интернет недоступен во время звонка.";
        case NSURLErrorDataNotAllowed:
            return @"Передача данных по сотовой сети запрещена.";
        default:
            return [NSString stringWithFormat:@"Не удалось связаться с сервером (код %ld).", (long)error.code];
    }
}

NSError *HRNetworkErrorLocalized(NSError *error)
{
    if (!error || !HRIsNetworkError(error)) return error;
    
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithDictionary:error.userInfo];
    [userInfo setObject:HRNetworkErrorText(error) forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:error.domain code:error.code userInfo:userInfo];
}
