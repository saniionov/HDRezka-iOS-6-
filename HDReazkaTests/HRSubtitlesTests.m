#import <SenTestingKit/SenTestingKit.h>
#import "HRSubtitles.h"
#import "HRDownloadTask.h"

// Тексты в тестах составлены вручную, сеть не используется
@interface HRSubtitlesTests : SenTestCase
@end

@implementation HRSubtitlesTests

- (void)testRussianIsChosen
{
    NSString *source = @"[English]https://s.example.com/en.vtt,[Русский (форс.)]https://s.example.com/f.vtt,[Русский]https://s.example.com/ru.vtt,[Українська]https://s.example.com/ua.vtt";
    STAssertEqualObjects([[HRSubtitles russianURLFromSource:source] absoluteString], @"https://s.example.com/ru.vtt", nil);
    
    source = @"[English]https://s.example.com/en.vtt,[Русские]//s.example.com/ru.vtt";
    STAssertEqualObjects([[HRSubtitles russianURLFromSource:source] absoluteString], @"https://s.example.com/ru.vtt", nil);
}

- (void)testNoRussian
{
    STAssertNil([HRSubtitles russianURLFromSource:@"[English]https://s.example.com/en.vtt"], nil);
    STAssertNil([HRSubtitles russianURLFromSource:@""], nil);
    STAssertNil([HRSubtitles russianURLFromSource:nil], nil);
}

- (void)testWebVTT
{
    NSString *text = @"WEBVTT\r\n\r\n1\r\n00:00:05.000 --> 00:00:07.500 align:middle\r\n<i>Привет</i>, мир\r\nКак &amp; дела\r\n\r\n"
    "2\r\n01:00.000 --> 01:02.000\r\nБез часов\r\n";
    HRSubtitles *subtitles = [[HRSubtitles alloc] initWithText:text];
    STAssertNil([subtitles textAtTime:4.9], nil);
    STAssertEqualObjects([subtitles textAtTime:5.0], @"Привет, мир\nКак & дела", nil);
    STAssertEqualObjects([subtitles textAtTime:7.4], @"Привет, мир\nКак & дела", nil);
    STAssertNil([subtitles textAtTime:7.5], nil);
    STAssertEqualObjects([subtitles textAtTime:61.0], @"Без часов", nil);
    STAssertNil([subtitles textAtTime:5000.0], nil);
}

- (void)testSRT
{
    HRSubtitles *subtitles = [[HRSubtitles alloc] initWithText:@"1\n01:02:03,500 --> 01:02:04,000\nТекст\n\n"];
    STAssertEqualObjects([subtitles textAtTime:3723.6], @"Текст", nil);
}

- (void)testOverlapAndOrder
{
    NSString *text = @"WEBVTT\n\n00:20.000 --> 00:21.000\nТретья\n\n00:10.000 --> 00:15.000\nПервая\n\n00:12.000 --> 00:13.000\nВторая\n";
    HRSubtitles *subtitles = [[HRSubtitles alloc] initWithText:text];
    STAssertEqualObjects([subtitles textAtTime:12.5], @"Первая\nВторая", nil);
    STAssertEqualObjects([subtitles textAtTime:14.0], @"Первая", nil);
    STAssertEqualObjects([subtitles textAtTime:20.5], @"Третья", nil);
}

- (void)testFileNextToVideo
{
    HRDownloadTask *task = [[HRDownloadTask alloc] init];
    task.localFilePath = @"/Downloads/Доктор Кто - Сезон 1. Серия 2 (15_s1_e2).mp4";
    STAssertEqualObjects([task subtitlesFilePath], @"/Downloads/Доктор Кто - Сезон 1. Серия 2 (15_s1_e2).vtt", nil);
}

- (void)testNotSubtitles
{
    STAssertNil([[HRSubtitles alloc] initWithText:@"<html><body>404</body></html>"], nil);
    STAssertNil([[HRSubtitles alloc] initWithText:@"WEBVTT\n\nabc --> def\nТекст\n"], nil);
    STAssertNil([[HRSubtitles alloc] initWithText:nil], nil);
}

@end
