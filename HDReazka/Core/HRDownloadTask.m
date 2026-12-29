#import "HRDownloadTask.h"

@implementation HRDownloadTask

- (id)init
{
    self = [super init];
    if (self) {
        _status = HRDownloadStatusWaiting;
        _progress = 0.0f;
    }
    return self;
}

- (NSString *)subtitlesFilePath
{
    return [[self.localFilePath stringByDeletingPathExtension] stringByAppendingPathExtension:@"vtt"];
}

- (BOOL)getMovieId:(NSString **)movieId season:(NSInteger *)season episode:(NSInteger *)episode
{
    if ([self.taskId length] == 0) return NO;
    
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^(\\d+)_(?:movie|s(\\d+)_e(\\d+))$" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:self.taskId options:0 range:NSMakeRange(0, [self.taskId length])];
    if (!match) return NO;
    
    BOOL isSeries = ([match rangeAtIndex:2].location != NSNotFound);
    if (movieId) *movieId = [self.taskId substringWithRange:[match rangeAtIndex:1]];
    if (season) *season = isSeries ? [[self.taskId substringWithRange:[match rangeAtIndex:2]] integerValue] : 0;
    if (episode) *episode = isSeries ? [[self.taskId substringWithRange:[match rangeAtIndex:3]] integerValue] : 0;
    return YES;
}

@end