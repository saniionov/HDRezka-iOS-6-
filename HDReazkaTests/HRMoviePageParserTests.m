#import <SenTestingKit/SenTestingKit.h>
#import "HRMoviePageParser.h"
#import "HRMovie.h"

// Разметка в тестах составлена вручную по образцу страниц сайта, сеть не используется

@interface HRMoviePageParserTests : SenTestCase
@end

@implementation HRMoviePageParserTests

- (HRMovie *)movieWithId:(NSString *)movieId
{
    HRMovie *movie = [[HRMovie alloc] init];
    movie.movieId = movieId;
    movie.detailURLString = @"https://example.com/films/drama/646-film.html";
    return movie;
}

- (NSString *)seriesHTML
{
    return @"<div class=\"b-post__description_text\"> Первая строка<br>Вторая <b>строка</b> </div>"
    "<ul id=\"translators-list\">"
    "<li title=\"Дубляж\" class=\"b-translator__item active\" data-translator_id=\"56\">Дубляж</li>"
    "<li title=\"Студия\" class=\"b-translator__item b-prem_translator\" data-translator_id=\"111\">Студия <img src=\"ua.png\"/></li>"
    "<li title=\"Дубляж\" class=\"b-translator__item\" data-translator_id=\"56\">Дубляж</li></ul>"
    "<ul id=\"simple-seasons-tabs\">"
    "<li class=\"b-simple_season__item active\" data-tab_id=\"1\">Сезон 1</li>"
    "<li class=\"b-simple_season__item\" data-tab_id=\"2\"></li></ul>"
    "<ul id=\"simple-episodes-list-1\">"
    "<li class=\"b-simple_episode__item active\" data-id=\"45\" data-season_id=\"1\" data-episode_id=\"1\">Серия 1</li>"
    "<li class=\"b-simple_episode__item\" data-id=\"45\" data-season_id=\"1\" data-episode_id=\"2\">Серия 2</li></ul>"
    "<ul id=\"simple-episodes-list-2\">"
    "<li class=\"b-simple_episode__item\" data-id=\"45\" data-season_id=\"2\" data-episode_id=\"1\">Серия 1</li></ul>"
    "<script>sof.tv.initCDNSeriesEvents(45, 56, 1, 1, false, 'example.com');</script>";
}

- (NSString *)filmHTML
{
    return @"<div class=\"b-post__title\"><h1>Фильм</h1></div>"
    "<script>sof.tv.initCDNMoviesEvents(646, 110, 0, 0, 0, 'example.com');</script>";
}

- (NSArray *)valuesForKey:(NSString *)key inItems:(NSArray *)items
{
    return [items valueForKey:key];
}

#pragma mark - Страница

- (void)testSeriesPage
{
    HRMovie *movie = [self movieWithId:@"45"];
    HRMoviePage *page = [HRMoviePageParser parsePageHTML:[self seriesHTML] forMovie:movie];
    
    STAssertTrue(page.isSeries, nil);
    STAssertTrue(movie.isSeries, @"Признак сериала должен попасть и в карточку");
    STAssertEqualObjects(page.descriptionText, @"Первая строка\nВторая строка", nil);
    STAssertEquals(page.defaultTranslatorId, (NSInteger)56, nil);
}

- (void)testTranslators
{
    HRMoviePage *page = [HRMoviePageParser parsePageHTML:[self seriesHTML] forMovie:[self movieWithId:@"45"]];
    NSArray *ids = @[@56, @111];
    NSArray *names = @[@"Дубляж", @"Студия"];
    STAssertEqualObjects([self valuesForKey:@"id" inItems:page.translators], ids, @"Повтор озвучки не должен попасть в список");
    STAssertEqualObjects([self valuesForKey:@"name" inItems:page.translators], names, nil);
    STAssertFalse([[[page.translators objectAtIndex:0] objectForKey:@"premium"] boolValue], nil);
    STAssertTrue([[[page.translators lastObject] objectForKey:@"premium"] boolValue], @"Премиальная озвучка не распознана");
}

- (void)testFilmPage
{
    HRMovie *movie = [self movieWithId:@"646"];
    movie.isSeries = YES;
    HRMoviePage *page = [HRMoviePageParser parsePageHTML:[self filmHTML] forMovie:movie];
    
    STAssertFalse(page.isSeries, nil);
    STAssertFalse(movie.isSeries, @"Страница фильма должна исправить неверный признак");
    STAssertEqualObjects(page.descriptionText, @"Описание отсутствует.", nil);
    STAssertEquals([page.seasonsData count], (NSUInteger)0, nil);
    STAssertEquals([page.translators count], (NSUInteger)1, @"Без списка озвучек остаётся одна, по умолчанию");
    STAssertEqualObjects([[page.translators lastObject] objectForKey:@"id"], @110, nil);
}

- (void)testMovieIdIsFilledOnlyWhenEmpty
{
    HRMovie *movie = [self movieWithId:nil];
    [HRMoviePageParser parsePageHTML:[self filmHTML] forMovie:movie];
    STAssertEqualObjects(movie.movieId, @"646", @"ID берётся из адреса страницы");
    
    movie = [self movieWithId:nil];
    movie.detailURLString = @"https://example.com/other";
    [HRMoviePageParser parsePageHTML:[self seriesHTML] forMovie:movie];
    STAssertEqualObjects(movie.movieId, @"45", @"ID берётся из скрипта");
    
    movie = [self movieWithId:@"7"];
    [HRMoviePageParser parsePageHTML:[self filmHTML] forMovie:movie];
    STAssertEqualObjects(movie.movieId, @"7", @"Известный ID не меняется");
}

- (void)testUnknownPage
{
    HRMoviePage *page = [HRMoviePageParser parsePageHTML:@"<html></html>" forMovie:[self movieWithId:@"1"]];
    STAssertEquals([page.translators count], (NSUInteger)0, nil);
    STAssertEquals([page.seasonsData count], (NSUInteger)0, nil);
    STAssertEquals(page.defaultTranslatorId, (NSInteger)0, nil);
}

#pragma mark - Сезоны и серии

- (void)testSeasonsAndEpisodes
{
    NSArray *seasons = [HRMoviePageParser parseSeasonsFromHTML:[self seriesHTML] episodesHTML:[self seriesHTML]];
    NSArray *ids = @[@1, @2];
    NSArray *titles = @[@"Сезон 1", @"Сезон 2"];
    NSArray *episodeNames = @[@"Серия 1", @"Серия 2"];
    STAssertEqualObjects([self valuesForKey:@"id" inItems:seasons], ids, nil);
    STAssertEqualObjects([self valuesForKey:@"title" inItems:seasons], titles, @"Пустое название заменяется номером");
    
    NSArray *episodes = [[seasons objectAtIndex:0] objectForKey:@"episodes"];
    STAssertEqualObjects([self valuesForKey:@"id" inItems:episodes], ids, nil);
    STAssertEqualObjects([self valuesForKey:@"name" inItems:episodes], episodeNames, nil);
    STAssertEquals([[[seasons lastObject] objectForKey:@"episodes"] count], (NSUInteger)1, nil);
}

- (void)testSeasonsWithBadServerValues
{
    // Вместо строки сервер может прислать null или false
    STAssertEquals([[HRMoviePageParser parseSeasonsFromHTML:nil episodesHTML:nil] count], (NSUInteger)0, nil);
    STAssertEquals([[HRMoviePageParser parseSeasonsFromHTML:(NSString *)[NSNull null] episodesHTML:(NSString *)@(NO)] count], (NSUInteger)0, nil);
    
    NSArray *seasons = [HRMoviePageParser parseSeasonsFromHTML:[self seriesHTML] episodesHTML:(NSString *)[NSNull null]];
    STAssertEquals([seasons count], (NSUInteger)2, nil);
    STAssertEquals([[[seasons lastObject] objectForKey:@"episodes"] count], (NSUInteger)0, nil);
}

@end
