#import <UIKit/UIKit.h>

// Шапка карточки: постер, «В избранное», название, описание и, на iPad, кнопки просмотра и загрузки.
// Действия кнопкам назначает контроллер. При повороте он собирает шапку заново под новую ширину.
@interface HRMovieHeaderView : UIView

@property (nonatomic, strong, readonly) UIImageView *posterImageView;
@property (nonatomic, strong, readonly) UIButton *favoriteButton;
@property (nonatomic, strong, readonly) UIButton *playButton;      // только iPad, на iPhone nil
@property (nonatomic, strong, readonly) UIButton *downloadButton;  // только iPad, на iPhone nil

// descriptionText: уже загруженное описание или nil, тогда показывается «Загрузка описания...»
- (id)initWithWidth:(CGFloat)width title:(NSString *)title descriptionText:(NSString *)descriptionText;

- (NSString *)descriptionText;
- (void)showDescriptionText:(NSString *)text;

- (void)setStreamReady:(BOOL)ready;
- (void)setFavorite:(BOOL)favorite;

@end
