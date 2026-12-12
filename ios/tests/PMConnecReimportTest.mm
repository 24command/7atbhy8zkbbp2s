// Standalone simulator test driver. No Unity, Metal, or live user library.
#import "../PhiMod/Sources/PMContentStore.h"
#import "../PhiMod/Sources/PMDiagnostics.h"
#import "../PhiMod/Sources/PMRPENSkinResource.h"
#import <UIKit/UIKit.h>
#include <cstdio>
#include <cstdlib>

namespace pmcontent { NSDictionary *cachedOfficialSnapshot() { return @{}; } }
void PMDiagnosticsWrite(const char *message) { fprintf(stderr, "%s\n", message); }
static NSString *testRoot;
@interface FixtureStore : PMContentStore
@end
@implementation FixtureStore
- (NSString *)root { return testRoot; }
@end

// Both decodes use the same color space. Allow PNG re-encoding/color-management
// rounding, but reject an all-black replacement or an unrelated noise texture.
static bool coverPixels(NSString *path, uint8_t (&pixels)[32*18*4]) {
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img.CGImage) return false;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, 32, 18, 8, 32*4, rgb,
                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(rgb);
    if (!ctx) return false;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, 32, 18), img.CGImage);
    CGContextRelease(ctx);
    return true;
}
static bool coverMatches(NSString *folder) {
    uint8_t source[32*18*4] = {}, cover[32*18*4] = {};
    if (!coverPixels([folder stringByAppendingPathComponent:@"background/Frame 38.png"], source) ||
        !coverPixels([folder stringByAppendingPathComponent:@"image.png"], cover)) return false;
    int sum = 0, delta = 0;
    for (size_t i=0; i<sizeof(source); ++i) if (i%4 != 3) {
        sum += source[i]; delta += std::abs(int(source[i])-int(cover[i]));
    }
    return sum > 32*18*3*20 && delta < 32*18*3*8;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 3) return 2;
    testRoot = [NSString stringWithUTF8String:argv[2]];
    if (!testRoot.isAbsolutePath || [NSFileManager.defaultManager fileExistsAtPath:testRoot]) return 2;
    NSURL *zip = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
    NSURL *roundTrip = nil;
    for (int i=0; i<3; ++i) { @autoreleasepool {
        FixtureStore *store = [FixtureStore new]; // reload the persisted library each time
        NSError *error = nil;
        if (![store importURL:(i==2 ? roundTrip : zip) chapter:@"pm_local" error:&error]) {
            NSLog(@"Import %d failed: %@", i+1, error); return 1;
        }
        NSDictionary *row = [[store snapshot][@"songs"] lastObject];
        NSString *folder = [store asset:row[@"id"]];
        if (![folder isEqualToString:[[testRoot stringByAppendingPathComponent:@"assets/songs"]
                                      stringByAppendingPathComponent:row[@"id"]]]) return 1;
        if (!coverMatches(folder)) { NSLog(@"Incorrect cover pixels in %@", folder); return 1; }
        for (NSString *file in @[@"config.json", @"main.glsl", @"tex/FD_Noise.png"]) {
            if (!PMRPENSkinFile(folder, @"shader/NoiseField", file)) {
                NSLog(@"Import %d: missing %@ in %@", i+1, file, folder); return 1;
            }
        }
        if (i==2 && (![row[@"offsetMs"] isEqual:@(-37.5)] ||
                     [store managerOffsetMsForChart:row[@"id"]] != -37.5)) {
            NSLog(@"Manager correction lost on export/reimport"); return 1;
        }
        if (i==1) {
            NSDictionary *edited = [store snapshot];
            NSMutableDictionary *song = [edited[@"songs"] lastObject];
            song[@"offsetMs"] = @(-37.5);
            if (![store commit:edited error:&error]) { NSLog(@"Save failed: %@", error); return 1; }
            NSURL *out = [store exportSong:row[@"id"] error:&error];
            // The next store initialization cleans exports/. Keep the test input outside it.
            roundTrip = [NSURL fileURLWithPath:[testRoot stringByAppendingPathComponent:@"roundtrip.zip"]];
            if (!out || ![NSFileManager.defaultManager copyItemAtURL:out toURL:roundTrip error:&error]) {
                NSLog(@"Export failed: %@", error); return 1;
            }
        }
    }}
    return 0;
}}
