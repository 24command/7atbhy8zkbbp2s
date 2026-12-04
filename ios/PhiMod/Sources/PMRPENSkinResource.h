#pragma once
#import <Foundation/Foundation.h>
// Paths in a packaged RPEN skin are relative to its own shader/<skin>/ folder,
// not to extensions/ (the independently-normalized extra.json resource tree).
NSString * _Nullable PMRPENSkinFile(NSString * _Nonnull songFolder, NSString * _Nonnull skin,
                                    NSString * _Nonnull relativeFile);
