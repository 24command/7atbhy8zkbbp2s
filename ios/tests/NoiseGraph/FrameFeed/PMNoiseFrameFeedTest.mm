#import "PMNoiseFrameFeed.hpp"
#include <cassert>
#include <cstring>
using namespace pmnoise;
namespace {
template <class Predicate> void wait(Predicate ready) {
    double end = NSProcessInfo.processInfo.systemUptime + 10;
    while (!ready()) {
        assert(NSProcessInfo.processInfo.systemUptime < end);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.002]];
    }
}
FrameFeed::Ptr load(NSString *root, bool ok = true, NSString *bundle = nil) {
    FrameFeed::Ptr feed;
    bool done = false;
    FrameFeed::preload(root, bundle, [&](FrameFeed::Ptr f, NSError *e) {
        assert(NSThread.isMainThread && bool(f) == ok && bool(e) != ok);
        feed = std::move(f);
        done = true;
    });
    wait([&] { return done; });
    return feed;
}
void put(NSString *path, id json) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:nullptr];
    assert([data writeToFile:path atomically:YES]);
}
// Optional local ZIP, staged by run_noise_graph.py. No bundled file fallback.
void connec(NSString *root) {
    auto feed = load(root);
    assert(feed->skins().size() == 1 && !feed->needsProjection());
    const auto &skin = feed->skins()[0];
    assert(skin.graph.draws.size() == 14 && skin.graph.targets.size() == 7);
    assert(skin.graph.parameters.at("outlineColor")[1] == .33018857); // not the white editor preset
    for (const auto &draw : skin.graph.draws)
        for (const auto &b : draw.bindings)
            if (b.kind == gpu::Binding::Asset) assert(!skin.readImage(b.name).empty());
    auto sample = [&](double t, bool flip) {
        feed->tick(t, 1920, 1080, {}, nullptr, flip);
        std::shared_ptr<const FeedSnapshot> shot;
        wait([&] { shot = feed->latest(); return shot && shot->chartSeconds == t; });
        assert(shot->layers.size() == 1 && shot->presenterFrames.size() == 1);
        assert(shot->layers[0].frame.time == t && shot->layers[0].frame.touches.empty());
        return shot;
    };
    auto intro = sample(0, false), visible = sample(2, false), mirrored = sample(2, true);
    const auto &mask = visible->layers[0].mask;
    assert(mask.width == 240 && mask.height == 135);
    unsigned lit = 0, asymmetric = 0;
    for (int y = 0; y < mask.height; ++y)
        for (int x = 0; x < mask.width; ++x) {
            auto i = 4 * (y * mask.width + x), j = 4 * (y * mask.width + mask.width - 1 - x);
            assert(!intro->layers[0].mask.rgba[i]);
            assert(mask.rgba[i] == 0 || mask.rgba[i] == 4);
            assert(!std::memcmp(&mirrored->layers[0].mask.rgba[j], &mask.rgba[i], 4));
            lit += mask.rgba[i] == 4;
            asymmetric += mask.rgba[i] != mask.rgba[j];
        }
    assert(lit == 5828 && asymmetric); // offline ConneC point/geometry reference at 2 s
    feed->teardown();
    puts("PASS installed ConneC: defaults, 14 draws and exact intro/disabled/mirrored masks");
}

}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 3 && !std::strcmp(argv[1], "--connec")) {
            connec([NSString stringWithUTF8String:argv[2]]);
            return 0;
        }
        assert(argc == 2);
        auto fm = NSFileManager.defaultManager;
        NSString *fixture = [NSString stringWithUTF8String:argv[1]];
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert([fm copyItemAtPath:fixture toPath:root error:nullptr]);
        auto path = [root stringByAppendingPathComponent:@"source.rpe.json"];
        NSMutableDictionary *chart = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path]
                                                                     options:NSJSONReadingMutableContainers
                                                                       error:nullptr];
        chart[@"META"] = @{@"offset" : @1500};
        chart[@"noiseAreaLayers"] = @[
            @{@"id" : @"bare"}, @{@"id" : @"default", @"skin" : @"shader/Check"},
            @{@"id" : @"unsupported", @"skin" : @"shader/Missing"},
            @{@"id" : @"last",
              @"skin" : @"shader/Check",
              @"parameters" : @{@"touchReleaseDuration" : @0.25}}
        ];
        chart[@"blockAreaList"][0][@"activeIntervals"] = @[
            @{@"startTime" : @[ @0, @0, @1 ],
              @"endTime" : @[ @2, @0, @1 ]}
        ];
        put(path, chart);
        auto feed = load(root);
        assert(feed->skins().size() == 2 && !feed->latest());
        // Built-in fallback + required camera: the displayed right-half contact
        // unprojects into the active left half. Omitting the next camera invalidates it.
        auto bundle = [root stringByAppendingPathComponent:@"noise-skins"];
        assert([fm createDirectoryAtPath:bundle withIntermediateDirectories:NO attributes:nil error:nullptr]);
        assert([fm copyItemAtPath:[root stringByAppendingPathComponent:@"shader/Check"]
                           toPath:[bundle stringByAppendingPathComponent:@"NoiseField"]
                            error:nullptr]);
        chart[@"noiseAreaLayers"] = @[ @{@"id" : @"default", @"skin" : @"shader/NoiseField"} ];
        chart[@"globalEvents"] = @{@"types" : @{@"spatial-camera/position" : @[]}};
        put(path, chart);
        auto cameraFeed = load(root, true, bundle);
        assert(cameraFeed->skins().size() == 1);
        Projection translate{1, 0, 1, 0, 1, 0, 0, 0, 1};
        cameraFeed->tick(0, 16, 8, {{8, .75, .5}}, &translate);
        std::shared_ptr<const FeedSnapshot> projected;
        wait([&] {
            projected = cameraFeed->latest();
            return bool(projected);
        });
        assert(projected->layers[0].frame.touches.size() == 1 && projected->layers[0].frame.touches[0][0] == .75);
        cameraFeed->tick(.1, 16, 8, {});
        assert(!cameraFeed->latest());
        cameraFeed->teardown();
        assert([fm removeItemAtPath:[root stringByAppendingPathComponent:@"shader"] error:nullptr]);
        assert([fm removeItemAtPath:path error:nullptr]); // no parsing, shader or file lookup during a tick
        using Shot = std::shared_ptr<const FeedSnapshot>;
        auto sample = [&](double t, const std::vector<DownTouch> &down, int width = 16,
                          bool flip = false) -> Shot {
            auto prev = feed->latest();
            feed->tick(t, width, 8, down, nullptr, flip);
            Shot shot;
            wait([&] {
                shot = feed->latest();
                return shot && shot != prev && shot->chartSeconds == t && shot->viewport.first == unsigned(width);
            });
            assert(shot->layers.size() == 2 && shot->presenterFrames.size() == 2);
            for (size_t i = 0; i < 2; ++i) {
                assert(shot->layers[i].skinIndex == i && shot->presenterFrames[i].frame == &shot->layers[i].frame);
                assert(shot->presenterFrames[i].mask == &shot->layers[i].mask);
            }
            return shot;
        };
        // Left half active. Near-right edge inside the mask but outside the touch inset.
        auto first = sample(.25, {{9, .3, .5}, {4, .2, .6}, {10, .499, .5}, {11, .75, .5}});
        const auto &l = first->layers.front();
        assert(l.frame.time == 1.75 && l.mask.width == 8 && l.mask.height == 4);
        assert(l.mask.rgba[0] == 1 && l.mask.rgba[7 * 4] == 0);
        assert(l.frame.touches.size() == 2 && l.frame.touches[0][0] == .2 && l.frame.touches[1][0] == .3);
        auto moved = sample(.5, {{9, .8, .5}}); // sticky after leaving; 4 has just released
        assert(moved->layers[0].frame.touches[1] == (std::array<double, 4>{.8, .5, .25, 1}));
        assert(moved->layers[0].frame.touches[0][3] == 0);
        auto paused = sample(.5, {{9, .8, .5}});
        assert(paused->layers[0].frame.touches == moved->layers[0].frame.touches);
        assert(&paused->layers[0].mask == &moved->layers[0].mask);
        auto later = sample(.75, {{9, .8, .5}});
        assert(later->layers[0].frame.touches.size() == 1 && later->layers[1].frame.touches.size() == 2);
        assert(later->layers[1].frame.touches[0][2] == .25); // inclusive release duration, per skin
        auto expired = sample(1.1, {});
        assert(expired->layers[0].mask.rgba[0] == 0 && l.mask.rgba[0] == 1); // old snapshot immutable
        auto rewind = sample(.25, {{9, .8, .5}});
        assert(rewind->layers[0].frame.touches.empty()); // backward clears latch
        auto mirrored = sample(.5, {{9, .8, .5}}, 16, true);
        assert(mirrored->layers[0].frame.touches[0][0] == .8); // hit mirrored; output displayed UV
        assert(mirrored->layers[0].mask.rgba[0] == 0 && mirrored->layers[0].mask.rgba[7 * 4] == 1);
        auto resized = sample(.75, {{9, .2, .5}}, 32, true);
        assert(resized->layers[0].frame.touches.empty() && resized->layers[0].mask.width == 16);
        feed->invalidate();
        assert(!feed->latest());
        std::vector<DownTouch> many;
        for (uint64_t i = 40; i; --i)
            many.push_back({i, .2 + i / 1000., .5});
        auto capped = sample(0, many);
        assert(capped->layers[0].frame.touches.size() == 32 &&
               capped->layers[0].frame.touches.back()[0] == .2 + 32 / 1000.);
        // Coalescing may skip masks, never contact edges: release then restart 1.
        feed->tick(.1, 16, 8, {});
        auto restarted = sample(.15, {{1, .25, .5}});
        assert(restarted->layers[0].frame.touches[0] == (std::array<double, 4>{.25, .5, 0, 1}));
        feed->tick(1, 1024, 1024, {});
        feed->invalidate();
        auto afterSeek = sample(2, {});
        assert(afterSeek->layers[0].frame.touches.empty());
        feed->tick(2, 0, 0, {});
        assert(!feed->latest());
        feed->tick(2, 1024, 1024, {});
        feed->teardown();
        feed->tick(3, 16, 8, many);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        assert(!feed->latest());
        assert(load(root)->skins().empty()); // missing source
        put(path, @{});
        assert(load(root)->skins().empty()); // no layers
        put(
            path,
            @{@"noiseAreaLayers" : @[ @{@"id" : @"broken", @"skin" : @"shader/Missing"} ]});
        assert(load(root)->skins().empty()); // unsupported graph
        put(
            path,
            @{@"noiseAreaLayers" : @[ @{@"id" : @"same"}, @{@"id" : @"same"} ]});
        assert(!load(root, false)); // bad chart, not a partial session
        assert([fm removeItemAtPath:root error:nullptr]);
        puts("PASS frame-feed preload, ordered presenter frames, clocks, masks, blocked touches and lifecycle");
        return 0;
    }
}
