#pragma once
#import <Foundation/Foundation.h>
#include <cerrno>
#include <sys/stat.h>

// Inspect each component below the library root without resolving symlinks.
// ENOENT is the only acceptable reason for an optional asset to be absent.
inline BOOL PMDeletionCheck(NSString *root, NSString *path, mode_t expected, BOOL optional,
                            BOOL *exists, NSError **error) {
    int failure = EINVAL;
    NSString *prefix = [root stringByAppendingString:@"/"];
    if ([path hasPrefix:prefix]) {
        NSArray *parts = [[path substringFromIndex:prefix.length] componentsSeparatedByString:@"/"];
        NSString *cursor = root;
        for (NSUInteger i = 0; i <= parts.count; ++i) {
            if (i) {
                NSString *part = parts[i-1];
                if (!part.length || [part isEqual:@"."] || [part isEqual:@".."]) break;
                cursor = [cursor stringByAppendingPathComponent:part];
            }
            struct stat st;
            if (lstat(cursor.fileSystemRepresentation, &st) != 0) {
                failure = errno;
                if (optional && failure == ENOENT) { if (exists) *exists = NO; return YES; }
                break;
            }
            if ((st.st_mode & S_IFMT) != (i == parts.count ? expected : S_IFDIR)) break;
            if (i == parts.count) { if (exists) *exists = YES; return YES; }
        }
    }
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:failure
                                        userInfo:@{NSFilePathErrorKey:path ?: @""}];
    return NO;
}
