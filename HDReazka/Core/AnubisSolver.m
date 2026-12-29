#import "AnubisSolver.h"
#import <CommonCrypto/CommonDigest.h>

// Решение занимает сетевую очередь, поэтому слишком долгую задачу бросаем
static const NSTimeInterval kAnubisMaxSolveTime = 60.0;

@implementation AnubisSolver

+ (NSString *)get:(NSURL *)url userAgent:(NSString *)ua {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                 timeoutInterval:30];
    [r setHTTPShouldHandleCookies:YES];
    [r setValue:ua forHTTPHeaderField:@"User-Agent"];
    [r setValue:@"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" forHTTPHeaderField:@"Accept"];
    [r setValue:[url absoluteString] forHTTPHeaderField:@"Referer"];
    
    NSHTTPURLResponse *resp = nil;
    NSError *err = nil;
    NSData *d = [NSURLConnection sendSynchronousRequest:r returningResponse:&resp error:&err];
    
    if (resp) {
        NSArray *newCookies = [NSHTTPCookie cookiesWithResponseHeaderFields:[resp allHeaderFields]
                                                                     forURL:[resp URL] ?: url];
        NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        for (NSHTTPCookie *c in newCookies) {
            if ([c.value length] == 0 || [c.value isEqualToString:@"deleted"]) {
                continue;
            }
            [storage setCookie:c];
            NSLog(@"[Anubis] Set-Cookie saved: %@ (len=%lu domain=%@ path=%@)",
                  c.name, (unsigned long)[c.value length], c.domain, c.path);
        }
    }
    
    NSLog(@"[Anubis] GET %@ -> status=%ld finalURL=%@ len=%lu err=%@",
          [url path],
          (long)[resp statusCode],
          [[resp URL] absoluteString],
          (unsigned long)[d length],
          err);
    
    if (!d || [resp statusCode] != 200) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

+ (NSDictionary *)challengeIn:(NSString *)html {
    NSRange a = [html rangeOfString:@"id=\"anubis_challenge\" type=\"application/json\">"];
    if (a.location == NSNotFound) return nil;
    NSString *tail = [html substringFromIndex:NSMaxRange(a)];
    NSRange b = [tail rangeOfString:@"</script>"];
    if (b.location == NSNotFound) return nil;
    NSData *json = [[tail substringToIndex:b.location] dataUsingEncoding:NSUTF8StringEncoding];
    return [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
}

+ (NSString *)hex:(const unsigned char *)h {
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [s appendFormat:@"%02x", h[i]];
    }
    return s;
}

static BOOL zeroBits(const unsigned char *h, int bits) {
    for (int i = 0; i < bits; i++) {
        if (h[i / 8] & (0x80 >> (i % 8))) return NO;
    }
    return YES;
}

// Решаем по одной задаче. Кто ждал, первым запросом увидит, что проверка уже пройдена, и сразу вернёт YES
+ (BOOL)passURL:(NSURL *)url userAgent:(NSString *)ua {
    @synchronized (self) {
        return [self solveURL:url userAgent:ua];
    }
}

+ (BOOL)solveURL:(NSURL *)url userAgent:(NSString *)ua {
    NSLog(@"[Anubis] START url=%@ ua=%@", [url absoluteString], ua);
    NSString *html = [self get:url userAgent:ua];
    if (!html) return NO;
    NSDictionary *root = [self challengeIn:html];
    if (!root) {
        NSLog(@"[Anubis] No challenge found on initial page -> YES");
        return YES;
    }
    
    NSString *algo = [root valueForKeyPath:@"rules.algorithm"];
    int difficulty = [[root valueForKeyPath:@"rules.difficulty"] intValue];
    NSString *data = [root valueForKeyPath:@"challenge.randomData"];
    NSString *cid = [root valueForKeyPath:@"challenge.id"];
    NSLog(@"[Anubis] Challenge: algorithm=%@ difficulty=%d", algo, difficulty);
    if (!data || !cid || difficulty < 0) return NO;
    
    NSDate *start = [NSDate date];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    NSString *answer = nil;
    
    if (([algo isEqualToString:@"fast"] || [algo isEqualToString:@"slow"]) && difficulty <= 6) {
        const char *d = [data UTF8String];
        size_t len = strlen(d);
        char *buf = malloc(len + 16);
        if (!buf) return NO;
        memcpy(buf, d, len);
        uint32_t nonce = 0;
        for (;; nonce++) {
            int n = snprintf(buf + len, 16, "%u", nonce);
            CC_SHA256(buf, (CC_LONG)(len + n), h);
            if (zeroBits(h, difficulty * 4)) break;
            if ((nonce & 0x3FFF) == 0x3FFF && -[start timeIntervalSinceNow] > kAnubisMaxSolveTime) {
                NSLog(@"[Anubis] Time limit exceeded -> NO");
                free(buf);
                return NO;
            }
        }
        free(buf);
        answer = [NSString stringWithFormat:@"response=%@&nonce=%u", [self hex:h], nonce];
    } else if ([algo isEqualToString:@"sha256"] && difficulty <= 24) {
        NSUInteger len = [data length] / 2;
        if (len == 0) return NO;
        unsigned char *buf = malloc(len + 4);
        if (!buf) return NO;
        for (NSUInteger i = 0; i < len; i++) {
            unsigned int b = 0;
            sscanf([[data substringWithRange:NSMakeRange(i * 2, 2)] UTF8String], "%2x", &b);
            buf[i] = (unsigned char)b;
        }
        BOOL little = buf[len - 1] >= 128;
        uint32_t nonce = 0;
        for (;; nonce++) {
            for (int i = 0; i < 4; i++) {
                buf[len + i] = (unsigned char)(nonce >> (8 * (little ? i : 3 - i)));
            }
            CC_SHA256(buf, (CC_LONG)(len + 4), h);
            if (zeroBits(h, difficulty)) break;
            if ((nonce & 0x3FFF) == 0x3FFF && -[start timeIntervalSinceNow] > kAnubisMaxSolveTime) {
                NSLog(@"[Anubis] Time limit exceeded -> NO");
                free(buf);
                return NO;
            }
        }
        free(buf);
        answer = [NSString stringWithFormat:@"response=%@&nonce=%u", [self hex:h], nonce];
    } else if ([algo isEqualToString:@"preact"] && difficulty * 0.08 < kAnubisMaxSolveTime) {
        [NSThread sleepForTimeInterval:difficulty * 0.08 + 0.2];
        const char *d = [data UTF8String];
        CC_SHA256(d, (CC_LONG)strlen(d), h);
        answer = [@"result=" stringByAppendingString:[self hex:h]];
    } else if ([algo isEqualToString:@"metarefresh"] && difficulty * 0.8 < kAnubisMaxSolveTime) {
        [NSThread sleepForTimeInterval:difficulty * 0.8 + 0.2];
        answer = [@"challenge=" stringByAppendingString:data];
    } else {
        NSLog(@"[Anubis] Unsupported algorithm=%@ difficulty=%d -> NO", algo, difficulty);
        return NO;
    }
    
    int ms = (int)(-[start timeIntervalSinceNow] * 1000) + 1;
    NSString *path = [NSString stringWithFormat:
                      @"/.within.website/x/cmd/anubis/api/pass-challenge?id=%@&%@&redir=%%2F&elapsedTime=%d",
                      cid, answer, ms];
    NSString *result = [self get:[[NSURL URLWithString:path relativeToURL:url] absoluteURL]
                       userAgent:ua];
    if (!result) {
        NSLog(@"[Anubis] pass-challenge returned nil -> NO");
        return NO;
    }
    
    BOOL hasChallengeAfter = ([self challengeIn:result] != nil);
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    NSString *targetHost = [[url host] lowercaseString];
    BOOL hasValidAnubisCookie = NO;
    NSMutableArray *cookieSummary = [NSMutableArray array];
    
    for (NSHTTPCookie *c in [storage cookies]) {
        if (!c.domain || !targetHost) continue;
        NSString *cDomain = [c.domain lowercaseString];
        if ([cDomain hasPrefix:@"."]) {
            cDomain = [cDomain substringFromIndex:1];
        }
        if ([targetHost isEqualToString:cDomain] || [targetHost hasSuffix:[@"." stringByAppendingString:cDomain]]) {
            [cookieSummary addObject:[NSString stringWithFormat:@"%@(len=%lu)", c.name, (unsigned long)[c.value length]]];
            if ([c.name rangeOfString:@"anubis-auth"].location != NSNotFound &&
                [c.value length] > 0 &&
                ![c.value isEqualToString:@"deleted"]) {
                hasValidAnubisCookie = YES;
            }
        }
    }
    
    NSLog(@"[Anubis] RESULT len=%lu elapsed=%dms hasChallengeAfter=%d hasValidAnubisCookie=%d cookies=%@",
          (unsigned long)[result length], ms, hasChallengeAfter, hasValidAnubisCookie, cookieSummary);
    
    return (!hasChallengeAfter || hasValidAnubisCookie);
}

@end