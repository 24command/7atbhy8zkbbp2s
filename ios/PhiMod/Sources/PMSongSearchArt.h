#pragma once
#import <UIKit/UIKit.h>

FOUNDATION_EXTERN UIFont *PMSearchFont(CGFloat size);

@interface PMSongSearchArt : UIControl
// ToolbarTile, Sheet, ResultSheet, Header, RowBackground, glass, clear, collapse
@property(nonatomic, copy) NSString *kind;
// Horizontal shift per point of height (default tan(15 degrees)).
@property(nonatomic) CGFloat slant;
@property(nonatomic, copy) NSString *text;
@end

@interface PMSongSearchRow : UITableViewCell
// title, artist, id, difficulty. The design row height is 64 points.
@property(nonatomic, copy) NSDictionary<NSString *, NSString *> *song;
@end
