#import <Foundation/Foundation.h>

@interface AnubisSolver : NSObject

+ (NSDictionary *)challengeIn:(NSString *)html;
+ (BOOL)passURL:(NSURL *)url userAgent:(NSString *)ua;

@end