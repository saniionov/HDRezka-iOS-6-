#import "HRDatabase.h"
#import "HRMovie.h"

// Меньше этого не запоминаем: видео только открыли
static const NSTimeInterval kMinimumSavedPosition = 60.0;
// С этой доли длины видео считается досмотренным: дальше обычно титры
static const double kFinishedFraction = 0.95;

@interface HRPlaybackPosition ()
@property (nonatomic, assign, readwrite) NSTimeInterval position;
@property (nonatomic, assign, readwrite) NSTimeInterval duration;
@end

static NSString *HRTimeText(NSTimeInterval time)
{
    NSInteger seconds = (NSInteger)time;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(seconds / 60), (long)(seconds % 60)];
}

@implementation HRPlaybackPosition

- (NSString *)positionText
{
    return HRTimeText(self.position);
}

- (NSString *)durationText
{
    return HRTimeText(self.duration);
}

@end

@interface HRDatabase ()
@property (nonatomic, assign) sqlite3 *db;
@property (nonatomic, copy) NSString *path;
@end

// Старые версии дописывали в info метку "[S:1 E:2] " при каждом сохранении, и метки копились
static NSString *HRInfoWithoutProgressMarkers(NSString *info)
{
    if ([info length] == 0) return @"";
    
    static NSRegularExpression *markerRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        markerRegex = [NSRegularExpression regularExpressionWithPattern:@"\\[S:[^\\]]*E:[^\\]]*\\]\\s*" options:0 error:nil];
    });
    NSString *clean = [markerRegex stringByReplacingMatchesInString:info options:0 range:NSMakeRange(0, [info length]) withTemplate:@""];
    return [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@implementation HRDatabase

+ (instancetype)sharedDatabase
{
    static HRDatabase *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[HRDatabase alloc] init];
    });
    return _instance;
}

- (id)init
{
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docsDir = ([paths count] > 0) ? [paths objectAtIndex:0] : nil;
    return [self initWithPath:[docsDir stringByAppendingPathComponent:@"hdrezka_storage.sqlite"]];
}

- (id)initWithPath:(NSString *)path
{
    self = [super init];
    if (self) {
        _path = [path copy];
        [self setupDatabase];
    }
    return self;
}

- (void)dealloc
{
    [self closeDatabase];
}

- (void)setupDatabase
{
    if (self.db) return;
    
    if (sqlite3_open([self.path UTF8String], &_db) == SQLITE_OK) {
        char *errMsg = NULL;
        
        const char *favTable = "CREATE TABLE IF NOT EXISTS favorites ("
        "movieId TEXT PRIMARY KEY, "
        "title TEXT, "
        "detailURLString TEXT, "
        "posterURLString TEXT, "
        "info TEXT, "
        "isSeries INTEGER, "
        "season TEXT, "
        "episode TEXT, "
        "translatorId TEXT);";
        if (sqlite3_exec(self.db, favTable, NULL, NULL, &errMsg) != SQLITE_OK) {
            if (errMsg) {
                NSLog(@"[HRDatabase] Ошибка создания таблицы favorites: %s", errMsg);
                sqlite3_free(errMsg);
                errMsg = NULL;
            }
        }
        
        const char *histTable = "CREATE TABLE IF NOT EXISTS history ("
        "movieId TEXT PRIMARY KEY, "
        "title TEXT, "
        "detailURLString TEXT, "
        "posterURLString TEXT, "
        "info TEXT, "
        "isSeries INTEGER, "
        "season TEXT, "
        "episode TEXT, "
        "translatorId TEXT, "
        "updatedAt INTEGER);";
        if (sqlite3_exec(self.db, histTable, NULL, NULL, &errMsg) != SQLITE_OK) {
            if (errMsg) {
                NSLog(@"[HRDatabase] Ошибка создания таблицы history: %s", errMsg);
                sqlite3_free(errMsg);
                errMsg = NULL;
            }
        }
        
        // Отдельно от history: там одна строка на сериал, и она перезаписывается целиком
        const char *positionTable = "CREATE TABLE IF NOT EXISTS positions ("
        "movieId TEXT, "
        "season INTEGER, "
        "episode INTEGER, "
        "position REAL, "
        "duration REAL, "
        "updatedAt INTEGER, "
        "PRIMARY KEY (movieId, season, episode));";
        if (sqlite3_exec(self.db, positionTable, NULL, NULL, &errMsg) != SQLITE_OK) {
            if (errMsg) {
                NSLog(@"[HRDatabase] Ошибка создания таблицы positions: %s", errMsg);
                sqlite3_free(errMsg);
                errMsg = NULL;
            }
        }
    } else {
        NSLog(@"[HRDatabase Ошибка] Не удалось открыть базу SQLite: %s", sqlite3_errmsg(self.db));
    }
}

- (BOOL)closeDatabase
{
    if (!self.db) return YES;
    
    int result = sqlite3_close(self.db);
    if (result == SQLITE_OK) {
        self.db = NULL;
        return YES;
    }
    
    NSLog(@"[HRDatabase Ошибка] Не удалось закрыть SQLite: %s", sqlite3_errmsg(self.db));
    return NO;
}

#pragma mark - Общее чтение

// Порядок столбцов: movieId, title, detailURLString, posterURLString, info, isSeries, season, episode, translatorId
- (NSArray *)moviesForQuery:(const char *)query
{
    NSMutableArray *results = [NSMutableArray array];
    if (!self.db) return results;
    
    sqlite3_stmt *stmt;
    
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            HRMovie *movie = [[HRMovie alloc] init];
            const char *mId = (const char *)sqlite3_column_text(stmt, 0);
            const char *t = (const char *)sqlite3_column_text(stmt, 1);
            const char *u = (const char *)sqlite3_column_text(stmt, 2);
            const char *p = (const char *)sqlite3_column_text(stmt, 3);
            const char *inf = (const char *)sqlite3_column_text(stmt, 4);
            int isSer = sqlite3_column_int(stmt, 5);
            const char *s = (const char *)sqlite3_column_text(stmt, 6);
            const char *e = (const char *)sqlite3_column_text(stmt, 7);
            const char *tr = (const char *)sqlite3_column_text(stmt, 8);
            
            if (mId) movie.movieId = [NSString stringWithUTF8String:mId];
            if (t) movie.title = [NSString stringWithUTF8String:t];
            if (u) movie.detailURLString = [NSString stringWithUTF8String:u];
            if (p) movie.posterURLString = [NSString stringWithUTF8String:p];
            if (inf) movie.info = HRInfoWithoutProgressMarkers([NSString stringWithUTF8String:inf]);
            movie.isSeries = (isSer == 1);
            
            NSInteger defaultNumber = movie.isSeries ? 1 : 0;
            movie.hasSavedSelection = YES;
            movie.savedSeason = s ? [[NSString stringWithUTF8String:s] integerValue] : defaultNumber;
            movie.savedEpisode = e ? [[NSString stringWithUTF8String:e] integerValue] : defaultNumber;
            movie.savedTranslatorId = tr ? [[NSString stringWithUTF8String:tr] integerValue] : 0;
            
            [results addObject:movie];
        }
    }
    sqlite3_finalize(stmt);
    return results;
}

// Постер фильма. Если у самого фильма его нет, ищет запросом и запоминает в movie
- (NSString *)posterForMovie:(HRMovie *)movie fallbackQuery:(const char *)query
{
    NSString *poster = movie.posterURLString ?: @"";
    if ([poster length] > 0) return poster;
    
    sqlite3_stmt *stmt;
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movie.movieId UTF8String], -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            const char *text = (const char *)sqlite3_column_text(stmt, 0);
            if (text) {
                poster = [NSString stringWithUTF8String:text];
                movie.posterURLString = poster;
            }
        }
    }
    sqlite3_finalize(stmt);
    return poster;
}

#pragma mark - Избранное

- (BOOL)addFavorite:(HRMovie *)movie
             season:(NSString *)season
            episode:(NSString *)episode
       translatorId:(NSString *)translatorId
{
    if (!self.db || !movie || !movie.movieId) return NO;
    
    BOOL isSeries = movie.isSeries || ([movie.detailURLString rangeOfString:@"/series/"].location != NSNotFound);
    NSString *sStr = isSeries ? (season ?: @"1") : @"0";
    NSString *eStr = isSeries ? (episode ?: @"1") : @"0";
    NSString *tStr = translatorId ?: @"0";
    
    // Точечный запрос постера из истории без загрузки всех записей
    NSString *posterToSave = [self posterForMovie:movie
                                    fallbackQuery:"SELECT posterURLString FROM history WHERE movieId = ? AND LENGTH(posterURLString) > 0 LIMIT 1;"];
    
    NSString *cleanInfo = HRInfoWithoutProgressMarkers(movie.info);
    
    const char *query = "INSERT OR REPLACE INTO favorites (movieId, title, detailURLString, posterURLString, info, isSeries, season, episode, translatorId) "
    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt;
    BOOL success = NO;
    
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movie.movieId UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 2, [movie.title UTF8String] ?: "", -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 3, [movie.detailURLString UTF8String] ?: "", -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 4, [posterToSave UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 5, [cleanInfo UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int(stmt, 6, isSeries ? 1 : 0);
        sqlite3_bind_text(stmt, 7, [sStr UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 8, [eStr UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 9, [tStr UTF8String], -1, SQLITE_TRANSIENT);
        
        if (sqlite3_step(stmt) == SQLITE_DONE) {
            success = YES;
        }
    }
    sqlite3_finalize(stmt);
    return success;
}

- (BOOL)removeFavoriteWithMovieId:(NSString *)movieId
{
    if (!self.db || !movieId) return NO;
    
    const char *query = "DELETE FROM favorites WHERE movieId = ?;";
    sqlite3_stmt *stmt;
    BOOL success = NO;
    
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movieId UTF8String], -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_DONE) {
            success = YES;
        }
    }
    sqlite3_finalize(stmt);
    return success;
}

- (BOOL)isFavorite:(NSString *)movieId
{
    if (!self.db || !movieId) return NO;
    
    const char *query = "SELECT 1 FROM favorites WHERE movieId = ? LIMIT 1;";
    sqlite3_stmt *stmt;
    BOOL exists = NO;
    
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movieId UTF8String], -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            exists = YES;
        }
    }
    sqlite3_finalize(stmt);
    return exists;
}

- (NSArray *)allFavorites
{
    return [self moviesForQuery:"SELECT movieId, title, detailURLString, posterURLString, info, isSeries, season, episode, translatorId FROM favorites;"];
}

#pragma mark - История просмотров

- (void)savePlaybackHistoryForMovie:(HRMovie *)movie
                             season:(NSString *)season
                            episode:(NSString *)episode
                       translatorId:(NSString *)translatorId
{
    if (!self.db || !movie || !movie.movieId) return;
    
    BOOL isSeries = movie.isSeries || ([movie.detailURLString rangeOfString:@"/series/"].location != NSNotFound);
    NSString *sStr = isSeries ? (season ?: @"1") : @"0";
    NSString *eStr = isSeries ? (episode ?: @"1") : @"0";
    NSString *tStr = translatorId ?: @"0";
    
    // Точечный запрос постера из избранного без загрузки всех записей
    NSString *posterToSave = [self posterForMovie:movie
                                    fallbackQuery:"SELECT posterURLString FROM favorites WHERE movieId = ? AND LENGTH(posterURLString) > 0 LIMIT 1;"];
    
    NSString *cleanInfo = HRInfoWithoutProgressMarkers(movie.info);
    
    long long now = (long long)[[NSDate date] timeIntervalSince1970];
    
    // 1. Запись в историю
    const char *query = "INSERT OR REPLACE INTO history (movieId, title, detailURLString, posterURLString, info, isSeries, season, episode, translatorId, updatedAt) "
    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt;
    
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movie.movieId UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 2, [movie.title UTF8String] ?: "", -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 3, [movie.detailURLString UTF8String] ?: "", -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 4, [posterToSave UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 5, [cleanInfo UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int(stmt, 6, isSeries ? 1 : 0);
        sqlite3_bind_text(stmt, 7, [sStr UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 8, [eStr UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt, 9, [tStr UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(stmt, 10, now);
        
        sqlite3_step(stmt);
    }
    sqlite3_finalize(stmt);
    
    // 2. Синхронизация позиции в Избранном (если фильм там сохранен)
    if ([self isFavorite:movie.movieId]) {
        const char *favUpdate = "UPDATE favorites SET season = ?, episode = ?, translatorId = ?, info = ?, "
        "posterURLString = CASE WHEN LENGTH(?) > 0 THEN ? ELSE posterURLString END "
        "WHERE movieId = ?;";
        sqlite3_stmt *favStmt;
        if (sqlite3_prepare_v2(self.db, favUpdate, -1, &favStmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(favStmt, 1, [sStr UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 2, [eStr UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 3, [tStr UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 4, [cleanInfo UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 5, [posterToSave UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 6, [posterToSave UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(favStmt, 7, [movie.movieId UTF8String], -1, SQLITE_TRANSIENT);
            sqlite3_step(favStmt);
        }
        sqlite3_finalize(favStmt);
    }
}

- (NSArray *)allHistory
{
    return [self moviesForQuery:"SELECT movieId, title, detailURLString, posterURLString, info, isSeries, season, episode, translatorId FROM history ORDER BY updatedAt DESC;"];
}

- (BOOL)clearHistory
{
    if (!self.db) return NO;
    
    char *errMsg = NULL;
    int rc = sqlite3_exec(self.db, "DELETE FROM history; DELETE FROM positions;", NULL, NULL, &errMsg);
    if (rc != SQLITE_OK) {
        if (errMsg) {
            NSLog(@"[HRDatabase] Ошибка очистки истории: %s", errMsg);
            sqlite3_free(errMsg);
        }
        return NO;
    }
    return YES;
}

#pragma mark - Место просмотра

- (void)savePosition:(NSTimeInterval)position
            duration:(NSTimeInterval)duration
          forMovieId:(NSString *)movieId
              season:(NSInteger)season
             episode:(NSInteger)episode
{
    if (!self.db || [movieId length] == 0) return;
    // Пока видео не загрузилось, плеер сообщает нули или NaN
    if (!isfinite(position) || !isfinite(duration) || duration <= 0.0) return;
    
    if (position >= duration * kFinishedFraction) {
        [self removePositionForMovieId:movieId season:season episode:episode];
        return;
    }
    // Прежнее место не трогаем: видео могли открыть и сразу закрыть
    if (position < kMinimumSavedPosition) return;
    
    const char *query = "INSERT OR REPLACE INTO positions (movieId, season, episode, position, duration, updatedAt) VALUES (?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(self.db, query, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movieId UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(stmt, 2, season);
        sqlite3_bind_int64(stmt, 3, episode);
        sqlite3_bind_double(stmt, 4, position);
        sqlite3_bind_double(stmt, 5, duration);
        sqlite3_bind_int64(stmt, 6, (long long)[[NSDate date] timeIntervalSince1970]);
        if (sqlite3_step(stmt) != SQLITE_DONE) {
            NSLog(@"[HRDatabase] Место просмотра не сохранено: %s", sqlite3_errmsg(self.db));
        }
    }
    sqlite3_finalize(stmt);
}

- (HRPlaybackPosition *)positionForMovieId:(NSString *)movieId
                                    season:(NSInteger)season
                                   episode:(NSInteger)episode
{
    if (!self.db || [movieId length] == 0) return nil;
    
    HRPlaybackPosition *result = nil;
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(self.db, "SELECT position, duration FROM positions WHERE movieId = ? AND season = ? AND episode = ?;", -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movieId UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(stmt, 2, season);
        sqlite3_bind_int64(stmt, 3, episode);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            result = [[HRPlaybackPosition alloc] init];
            result.position = sqlite3_column_double(stmt, 0);
            result.duration = sqlite3_column_double(stmt, 1);
        }
    }
    sqlite3_finalize(stmt);
    return result;
}

- (void)removePositionForMovieId:(NSString *)movieId season:(NSInteger)season episode:(NSInteger)episode
{
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(self.db, "DELETE FROM positions WHERE movieId = ? AND season = ? AND episode = ?;", -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, [movieId UTF8String], -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(stmt, 2, season);
        sqlite3_bind_int64(stmt, 3, episode);
        sqlite3_step(stmt);
    }
    sqlite3_finalize(stmt);
}

@end
