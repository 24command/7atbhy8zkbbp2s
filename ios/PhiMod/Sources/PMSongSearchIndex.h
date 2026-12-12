#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMSongSearchIndex : NSObject

/// Indexes title, artist and id once. Rebuild after changing those fields.
- (instancetype)initWithSongs:(NSArray<NSDictionary *> *)songs;

/// Returns up to 200 original dictionaries. total counts all matches before truncation.
- (NSArray<NSDictionary *> *)search:(nullable NSString *)query total:(NSUInteger * _Nullable)total;

@end

NS_ASSUME_NONNULL_END
