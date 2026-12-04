#import "PMRPENSkinResource.h"
#include <sys/stat.h>

static bool validRelative(NSString *value) {
    if (![value isKindOfClass:NSString.class] || !value.length || value.length > 4096) return false;
    for (NSUInteger i=0; i<value.length; ++i) {
        switch ([value characterAtIndex:i]) { case 0: case '\\': case ':': case '?': case '#': return false; }
    }
    for (NSString *p in [value componentsSeparatedByString:@"/"])
        if (!p.length || [p isEqualToString:@"."] || [p isEqualToString:@".."]) return false;
    return true;
}
NSString *PMRPENSkinFile(NSString *songFolder, NSString *skin, NSString *relativeFile) {
    if (![songFolder isAbsolutePath] || !validRelative(skin) || ![skin hasPrefix:@"shader/"] ||
        [skin componentsSeparatedByString:@"/"].count != 2 || !validRelative(relativeFile)) return nil;
    // Never follow symlinks beneath an imported chart, including a replaced
    // intermediate directory. The application/container itself may be aliased.
    NSString *p = songFolder.stringByResolvingSymlinksInPath;
    NSString *rel = [skin stringByAppendingPathComponent:relativeFile];
    struct stat st;
    for (NSString *c in [rel componentsSeparatedByString:@"/"]) {
        p = [p stringByAppendingPathComponent:c];
        if (lstat(p.fileSystemRepresentation, &st) != 0 || S_ISLNK(st.st_mode)) return nil;
    }
    return S_ISREG(st.st_mode) ? p : nil;
}
