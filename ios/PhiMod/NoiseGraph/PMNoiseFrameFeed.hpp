#pragma once
#import "PMNoisePresenter.hpp"
#include "../Core/PMNoiseMask.hpp"

namespace pmnoise {
struct DownTouch {
    uint64_t id;
    double u, v;
};
struct FeedLayer {
  private:
    std::shared_ptr<const Mask> storage; // unchanged geometry can share immutable bytes across ticks
  public:
    FeedLayer(size_t i, std::shared_ptr<const Mask> bytes, gpu::Frame sampled)
        : storage(std::move(bytes)), skinIndex(i), mask(*storage), frame(std::move(sampled)) {}
    size_t skinIndex; // index into this feed's skins(), NOT the source chart layer index
    const Mask &mask; // RGBA8 tightly packed, first row at chart v=0
    gpu::Frame frame;
};
struct FeedSnapshot {
    FeedSnapshot() = default;
    FeedSnapshot(const FeedSnapshot &) = delete; // presenterFrames borrows from layers
    FeedSnapshot &operator=(const FeedSnapshot &) = delete;
    double chartSeconds;
    gpu::Size viewport;
    std::vector<FeedLayer> layers;                         // one per prepared skin, in declaration order
    std::vector<gpu::PresenterLayerFrame> presenterFrames; // pass directly to encodePresenter
};
class FrameFeed {
  public:
    using Ptr = std::shared_ptr<FrameFeed>;
    using Completion = std::function<void(Ptr, NSError *)>;
    // One call per installed song session. bundledRoot is optional and directly
    // contains NoiseField/ and Ocean/. Completion always runs on main; compare
    // a session token before installing its result. No layers => empty skins().
    static void preload(NSString *folder, NSString *bundledRoot, Completion completion);
    const std::vector<gpu::InstalledSkin> &skins() const;
    bool needsProjection() const;
    // Main only. Geometry clock (Phira res.time), not audio time; the feed adds
    // META.offset/1000 ONLY to the shader clock. Chart viewport in physical pixels.
    // Supply ALL currently down IDs in displayed (post-camera, post-mirror)
    // bottom-origin chart UV. Optional current world homography copied on tick.
    // Pause by stopping ticks or repeating the frozen clock. On explicit seek
    // (including forward seek) call invalidate() BEFORE ticking the new time.
    void tick(double chartSeconds, int widthPx, int heightPx, const std::vector<DownTouch> &down,
              const Projection *projection = nullptr, bool flipX = false);
    void invalidate(); // main; forget touches, queued samples and published result
    void teardown();   // main; permanent invalidate. Release feed after render detaches.
    // Render thread: try once; on contention or no completed batch, null => bypass. A retained result owns all its
    // bytes. Fetch anew on every draw; never reuse a previous result on null.
    std::shared_ptr<const FeedSnapshot> latest() const;
    FrameFeed(const FrameFeed &) = delete;
    FrameFeed &operator=(const FrameFeed &) = delete;

  private:
    struct State;
    explicit FrameFeed(std::shared_ptr<State> s) : state(std::move(s)) {}
    std::shared_ptr<State> state;
};
} // namespace pmnoise
