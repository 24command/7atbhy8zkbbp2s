#import <UIKit/UIKit.h>

@interface PMSongSearchPanel : UIView
// Projected topBar ending at the rightmost stock button, in panel-local points.
@property(nonatomic) CGRect toolbarAnchor;
@property(nonatomic) CGRect switchBounds;
@property(nonatomic) CGFloat slant;
@property(nonatomic, copy) NSArray<NSDictionary *> *songs;
@property(nonatomic, copy) void (^selectSong)(NSDictionary *song, void (^completion)(BOOL success));
// Invoked synchronously on the main thread before each expansion.
@property(nonatomic, copy) void (^willOpen)(void);
@property(nonatomic, copy) void (^clickSound)(void);
@end
