#import <SenTestingKit/SenTestingKit.h>
#import "HRCatalogParser.h"
#import "HRMovie.h"

// Разметка в тестах составлена вручную по образцу карточек каталога, сеть не используется

@interface HRCatalogParserTests : SenTestCase
@end

@implementation HRCatalogParserTests

- (NSString *)filmCard
{
    return @"<div class=\"b-content__inline_item\" data-id=\"646\" data-url=\"https://example.com/films/drama/646-film.html\">"
    "<div class=\"b-content__inline_item-cover\"><a href=\"https://example.com/films/drama/646-film.html\">"
    "<img src=\"https://img.example.com/646.jpg\" height=\"250\" width=\"166\" alt=\"Фильм\" />"
    "<span class=\"cat films\"><i class=\"entity\">Фильм</i></span></a></div>"
    "<div class=\"b-content__inline_item-link\"><a href=\"https://example.com/films/drama/646-film.html\">Первый &amp; последний</a>"
    "<div>1994, США, Драмы</div></div></div>";
}

- (NSString *)seriesCard
{
    return @"<div class=\"b-content__inline_item\" data-id=\"45\" data-url=\"https://example.com/series/comedy/45-serial.html\">"
    "<div class=\"b-content__inline_item-cover\"><a href=\"https://example.com/series/comedy/45-serial.html\">"
    "<img src=\"https://img.example.com/45.jpg\" alt=\"Сериал\" /><span class=\"info\">1 сезон, 5 серия</span></a></div>"
    "<div class=\"b-content__inline_item-link\"><a href=\"https://example.com/series/comedy/45-serial.html\">Сериал</a>"
    "<div>2005 - ..., США, Комедии</div></div></div>";
}

- (HRMovie *)movieFromCard:(NSString *)card
{
    return [[HRCatalogParser parseCatalogHTML:card] lastObject];
}

#pragma mark - Каталог

- (void)testFilmFields
{
    NSArray *movies = [HRCatalogParser parseCatalogHTML:[self filmCard]];
    STAssertEquals([movies count], (NSUInteger)1, @"Должен быть один фильм");
    
    HRMovie *movie = [movies lastObject];
    STAssertEqualObjects(movie.movieId, @"646", nil);
    STAssertEqualObjects(movie.title, @"Первый & последний", nil);
    STAssertEqualObjects(movie.detailURLString, @"https://example.com/films/drama/646-film.html", nil);
    STAssertEqualObjects(movie.posterURLString, @"https://img.example.com/646.jpg", nil);
    STAssertEqualObjects(movie.info, @"1994, США, Драмы", nil);
    STAssertEqualObjects(movie.rating, @"", nil);
    STAssertFalse(movie.isSeries, @"Фильм принят за сериал");
    STAssertFalse(movie.hasSavedSelection, @"У фильма из каталога нет сохранённого выбора");
}

- (void)testSeriesIsDetectedByLink
{
    HRMovie *movie = [self movieFromCard:[self seriesCard]];
    STAssertTrue(movie.isSeries, @"Сериал не определён");
    STAssertEqualObjects(movie.info, @"2005 - ..., США, Комедии", nil);
}

- (void)testSeveralCardsKeepOrderAndDoNotMix
{
    NSString *html = [NSString stringWithFormat:@"<html><body>%@%@</body></html>", [self filmCard], [self seriesCard]];
    NSArray *movies = [HRCatalogParser parseCatalogHTML:html];
    STAssertEquals([movies count], (NSUInteger)2, nil);
    STAssertEqualObjects([[movies objectAtIndex:0] movieId], @"646", nil);
    STAssertEqualObjects([[movies lastObject] movieId], @"45", nil);
    STAssertEqualObjects([[movies lastObject] posterURLString], @"https://img.example.com/45.jpg", nil);
}

- (void)testPageWithoutMovies
{
    STAssertEquals([[HRCatalogParser parseCatalogHTML:nil] count], (NSUInteger)0, nil);
    STAssertEquals([[HRCatalogParser parseCatalogHTML:@""] count], (NSUInteger)0, nil);
    STAssertEquals([[HRCatalogParser parseCatalogHTML:@"<html><body>Ничего не найдено</body></html>"] count], (NSUInteger)0, nil);
}

- (void)testCardWithoutTitleIsSkipped
{
    NSString *html = [@"<div class=\"b-content__inline_item\" data-id=\"1\"></div>" stringByAppendingString:[self filmCard]];
    NSArray *movies = [HRCatalogParser parseCatalogHTML:html];
    STAssertEquals([movies count], (NSUInteger)1, nil);
    STAssertEqualObjects([[movies lastObject] movieId], @"646", nil);
}

- (void)testLazyPosterIsPreferred
{
    NSString *card = [[self filmCard] stringByReplacingOccurrencesOfString:@"<img src=\"https://img.example.com/646.jpg\""
                                                                withString:@"<img src=\"/i/spacer.gif\" data-original=\"https://img.example.com/lazy.jpg\""];
    STAssertEqualObjects([self movieFromCard:card].posterURLString, @"https://img.example.com/lazy.jpg", nil);
}

- (void)testSpacerIsNotPoster
{
    NSString *card = [[self filmCard] stringByReplacingOccurrencesOfString:@"https://img.example.com/646.jpg" withString:@"/i/spacer.gif"];
    STAssertEqualObjects([self movieFromCard:card].posterURLString, @"", nil);
}

- (void)testYearIsNotTakenFromLinks
{
    // Даты в адресах не должны попадать в описание, если строки с годом нет
    NSString *card = [[self filmCard] stringByReplacingOccurrencesOfString:@"<div>1994, США, Драмы</div>" withString:@""];
    card = [card stringByReplacingOccurrencesOfString:@"/646.jpg" withString:@"/2020/05/646.jpg"];
    STAssertEquals([[self movieFromCard:card].info length], (NSUInteger)0, nil);
}

- (void)testDubbingWordIsRemoved
{
    NSString *card = [[self filmCard] stringByReplacingOccurrencesOfString:@"1994, США" withString:@"Дубляж, 1994,&nbsp;США"];
    STAssertEqualObjects([self movieFromCard:card].info, @"1994, США, Драмы", nil);
}

- (void)testRating
{
    NSString *card = [[self filmCard] stringByReplacingOccurrencesOfString:@"<span class=\"cat films\">"
                                                                withString:@"<span class=\"rating\"> 8.7 </span><span class=\"cat films\">"];
    STAssertEqualObjects([self movieFromCard:card].rating, @"8.7", nil);
}

#pragma mark - Вспомогательные методы

- (void)testStrippingTags
{
    STAssertEqualObjects([HRCatalogParser stringByStrippingTags:@"<b>Один</b> <i class=\"x\">два</i>"], @"Один два", nil);
    STAssertEqualObjects([HRCatalogParser stringByStrippingTags:@"без тегов"], @"без тегов", nil);
    STAssertEqualObjects([HRCatalogParser stringByStrippingTags:nil], @"", nil);
}

- (void)testExtractBetween
{
    STAssertEqualObjects([HRCatalogParser extractBetween:@"[" and:@"]" from:@"a[b]c[d]"], @"b", nil);
    STAssertEqualObjects([HRCatalogParser extractBetween:@"[" and:@"]" from:@"]a[b"], @"", @"Нет закрывающей границы");
    STAssertEqualObjects([HRCatalogParser extractBetween:@"[" and:@"]" from:@"abc"], @"", nil);
    STAssertEqualObjects([HRCatalogParser extractBetween:@"[" and:@"]" from:nil], @"", nil);
}

#pragma mark - Следующие страницы

- (void)testNextPageInCategory
{
    NSString *html = @"<a href=\"https://example.com/other/page/9/\">9</a>"
    "<div class=\"b-navigation\"><span>1</span><a href=\"https://example.com/films/page/2/\">2</a>"
    "<a href=\"https://example.com/films/page/30/\">30</a>"
    "<a href=\"https://example.com/films/page/2/\"><span class=\"b-navigation__next i-sprt\">&nbsp;</span></a></div>"
    "<a href=\"https://example.com/films/page/8/\">8</a>";
    STAssertTrue([HRCatalogParser catalogHTML:html hasPage:2], nil);
    STAssertFalse([HRCatalogParser catalogHTML:html hasPage:3], @"Номер 30 принят за 3");
    STAssertFalse([HRCatalogParser catalogHTML:html hasPage:9], @"Ссылка до списка страниц");
    STAssertFalse([HRCatalogParser catalogHTML:html hasPage:8], @"Ссылка после списка страниц");
}

- (void)testNextPageInSearch
{
    NSString *html = @"<div class=\"b-navigation\"><a href=\"/search/?do=search&amp;subaction=search&amp;q=film&amp;page=1\">1</a>"
    "<span>2</span><a href=\"/search/?do=search&amp;subaction=search&amp;q=film&amp;page=3\">3</a></div>";
    STAssertTrue([HRCatalogParser catalogHTML:html hasPage:3], nil);
    STAssertFalse([HRCatalogParser catalogHTML:html hasPage:4], nil);
}

- (void)testNoNavigation
{
    STAssertFalse([HRCatalogParser catalogHTML:[self filmCard] hasPage:2], nil);
    STAssertFalse([HRCatalogParser catalogHTML:@"" hasPage:2], nil);
    STAssertFalse([HRCatalogParser catalogHTML:nil hasPage:2], nil);
}

- (void)testPagePaths
{
    STAssertEqualObjects([HRCatalogParser pathForPage:1 ofPath:@"/films/"], @"/films/", nil);
    STAssertEqualObjects([HRCatalogParser pathForPage:2 ofPath:@"/"], @"/page/2/", nil);
    STAssertEqualObjects([HRCatalogParser pathForPage:3 ofPath:@"/films/"], @"/films/page/3/", nil);
    STAssertEqualObjects([HRCatalogParser pathForPage:2 ofPath:@"/search/?do=search&q=a%20b"], @"/search/?do=search&q=a%20b&page=2", nil);
}

@end
