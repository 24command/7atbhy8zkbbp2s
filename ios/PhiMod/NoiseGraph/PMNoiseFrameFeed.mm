#import "PMNoiseFrameFeed.hpp"
#include "../Core/PMNoiseDecode.hpp"
#import <dispatch/dispatch.h>
#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <mutex>
#include <set>

namespace pmnoise {
namespace {
// PMNoiseSource's JSON view contract. Decode the same geometry directly from
// this DOM: loadInstalled also needs the original per-layer parameter objects.
struct Json {
    id value;
    decode::Kind kind() const {
        using namespace decode;
        if (!value)
            return Missing;
        if (value == NSNull.null)
            return Null;
        if ([value isKindOfClass:NSDictionary.class])
            return Object;
        if ([value isKindOfClass:NSArray.class])
            return Array;
        if ([value isKindOfClass:NSString.class])
            return String;
        if ([value isKindOfClass:NSNumber.class])
            return CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID() ? Bool : Number;
        throw std::invalid_argument("invalid JSON value");
    }
    Json operator[](const char *k) const {
        return { kind() == decode::Object ? value[@(k)] : nil };
    }
    Json at(size_t i) const { return {[(NSArray *)value objectAtIndex:i]}; }
    size_t size() const { return [(NSArray *)value count]; }
    double num() const { return [value doubleValue]; }
    bool boolean() const { return [value boolValue]; }
    std::string str() const {
        NSData *b = [value dataUsingEncoding:NSUTF8StringEncoding];
        return b.length ? std::string(static_cast<const char *>(b.bytes), b.length) : std::string();
    }
};
Json readChart(NSString *folder) {
    ensureNoise(folder.isAbsolutePath, "expected absolute installed song folder");
    NSString *path = [folder stringByAppendingPathComponent:@"source.rpe.json"];
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0 && errno == ENOENT)
        return {nil}; // non-RPE song
    ensureNoise(fd >= 0, "cannot open source.rpe.json");
    struct File {
        int fd;
        ~File() { close(fd); }
    } file{fd};
    struct stat st {};
    ensureNoise(fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size <= (64 << 20),
                "invalid source.rpe.json size or type");
    NSMutableData *data = [NSMutableData dataWithLength:size_t(st.st_size)];
    size_t pos = 0;
    while (pos < data.length) {
        auto n = read(fd, static_cast<char *>(data.mutableBytes) + pos, data.length - pos);
        if (n < 0 && errno == EINTR)
            continue;
        ensureNoise(n > 0, "short chart read");
        pos += size_t(n);
    }
    Json root{[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]};
    ensureNoise(root.kind() == decode::Object, "invalid source.rpe.json");
    return root;
}

gpu::InstalledSkin loadSkin(NSString *folder, NSDictionary *layer, NSString *bundle, size_t &imageBudget) {
    size_t loaded = 0;
    auto skin = gpu::loadInstalled(folder, layer, [bundle](NSString *name, NSString *rel) -> NSString * {
        if (!bundle)
            return nil;
        auto base = bundle.stringByStandardizingPath.stringByResolvingSymlinksInPath;
        auto path =
            [[base stringByAppendingPathComponent:name.lastPathComponent] stringByAppendingPathComponent:rel];
        path = path.stringByStandardizingPath.stringByResolvingSymlinksInPath;
        return [path hasPrefix:[base stringByAppendingString:@"/"]] ? path : nil;
    });
    // Presenter can rebuild viewport-specific slots without reading chart files.
    auto images = std::make_shared<std::map<std::string, std::vector<uint8_t>>>();
    for (const auto &d : skin.graph.draws)
        for (const auto &b : d.bindings)
            if (b.kind == gpu::Binding::Asset && !images->count(b.image.path)) {
                auto bytes = skin.readImage(b.image.path);
                if (bytes.size() > imageBudget - loaded)
                    throw std::runtime_error("song exceeds skin image budget");
                loaded += bytes.size();
                images->emplace(b.image.path, std::move(bytes));
            }
    imageBudget -= loaded;
    skin.readImage = [images](const std::string &key) { return images->at(key); };
    return skin;
}

// rpe_next_block::blocked: exact-one inversion (not parity), per layer,
// both regular AND touch-inset coverage. Ready/disabled never capture a touch.
bool blocks(const std::vector<Zone> &zones, Point p, float aspect) {
    bool normal[2]{};
    unsigned inversions[2]{};
    for (const auto &z : zones) {
        if (z.state != Active)
            continue;
        float c = std::cos(z.angle), s = std::sin(z.angle);
        float dx = float(p.x) - z.x, dy = (float(p.y) - z.y) / z.yScale;
        float x = std::abs(c * dx + s * dy), y = std::abs(c * dy - s * dx);
        float inset = .1f / aspect, sign = z.invert ? 1.f : -1.f;
        float ix = std::min(inset / std::hypot(c, s * z.yScale), z.hx * .5f);
        float iy = std::min(inset / std::hypot(s, c * z.yScale), z.hy * .5f);
        for (int i = 0; i < 2; ++i)
            if (x <= z.hx + i * sign * ix && y <= z.hy + i * sign * iy) {
                if (z.invert)
                    ++inversions[i];
                else
                    normal[i] = true;
            }
    }
    return (normal[0] != (inversions[0] == 1)) && (normal[1] != (inversions[1] == 1));
}
std::optional<Point> world(const DownTouch &t, float aspect, const Projection *m, bool flipX) {
    double x = (2 * t.u - 1) * (flipX ? -1 : 1), y = (2 * t.v - 1) / aspect;
    if (!m)
        return Point{x, y};
    // Solve projective X/Z=x, Y/Z=y; reject singular transforms and clipped depth.
    auto &a = *m;
    double A = a[0] - x * a[6], B = a[1] - x * a[7], C = x * a[8] - a[2];
    double D = a[3] - y * a[6], E = a[4] - y * a[7], F = y * a[8] - a[5], det = A * E - B * D;
    if (!std::isfinite(det) || det == 0)
        return {};
    Point p{(C * E - B * F) / det, (A * F - C * D) / det};
    double z = a[6] * p.x + a[7] * p.y + a[8];
    if (!(z >= .001 && z <= 150))
        return {};
    return p;
}
struct Job {
    uint64_t epoch;
    double clock;
    bool flipX;
    gpu::Size size;
    std::optional<Projection> camera;
    std::vector<std::vector<Zone>> zones;
    std::vector<gpu::Frame> frames;
};
struct CachedMask {
    std::vector<Zone> zones;
    std::weak_ptr<const Mask> bytes; // never keep invalidated snapshots alive
    bool matches(const std::vector<Zone> &other) const {
        return zones.size() == other.size() &&
               std::equal(zones.begin(), zones.end(), other.begin(), [](const Zone &a, const Zone &b) {
                   return a.x == b.x && a.y == b.y && a.hx == b.hx && a.hy == b.hy && a.angle == b.angle &&
                          a.yScale == b.yScale && a.invert == b.invert && a.state == b.state;
               });
    }
};
struct Contact {
    DownTouch touch;
    double began;
    std::optional<double> end;
};
}

struct FrameFeed::State {
    Chart chart;
    double offset = 0;
    std::vector<gpu::InstalledSkin> skins;
    std::vector<size_t> sourceIndex;
    std::vector<double> releases;
    double maxRelease = 0;

    // Tick producer only. Consume contact edges even when raster work coalesces.
    std::map<uint64_t, Contact> contacts;
    std::set<uint64_t> latched;
    std::optional<double> clock;
    gpu::Size viewport{};
    bool mirrored = false, stopped = false;

    std::mutex lock; // publication/mailbox only; never held while rasterizing
    uint64_t epoch = 0;
    bool running = false;
    std::unique_ptr<Job> pending;
    std::shared_ptr<const FeedSnapshot> published;

    // Only the elected drain worker accesses the cache. Epoch changes cover viewport/seek.
    uint64_t cachedEpoch = 0;
    std::optional<Projection> cachedCamera;
    std::vector<CachedMask> cached;
    void load(NSString *folder, NSString *bundle) {
        Json root = readChart(folder), layers = root["noiseAreaLayers"];
        if (layers.kind() == decode::Missing)
            return;
        // Mask scales come from the selected InstalledSkin graph; do not read
        // configs twice or make a missing optional skin poison the other layers.
        chart = decode::chart(root, [](const std::string &) { return Json{nil}; });
        offset = decode::num(root["META"]["offset"], 0) / 1000.;
        size_t imageBudget = 64u << 20; // compressed asset bytes across the session
        for (size_t i = 0; i < chart.layers.size(); ++i) {
            if (chart.layers[i].skin.empty())
                continue;
            try {
                auto skin = loadSkin(folder, layers.at(i).value, bundle, imageBudget);
                const auto &params = skin.graph.parameters;
                auto rel = params.find("touchReleaseDuration");
                double release = rel == params.end() || rel->second.size() != 1 ? .1 : rel->second.front();
                maxRelease = std::max(maxRelease, release);
                sourceIndex.push_back(i);
                releases.push_back(release);
                skins.push_back(std::move(skin));
            } catch (const std::runtime_error &ex) {
                NSLog(@"[PhiMod] Skipping noise layer %zu: %s", i, ex.what());
            }
        }
    }
    void sampleTouches(Job &j, const std::vector<DownTouch> &down, float aspect, bool flipX) {
        std::set<uint64_t> present, blocked;
        for (const auto &t : down) {
            if (!std::isfinite(t.u) || !std::isfinite(t.v))
                continue;
            present.insert(t.id);
            auto p = world(t, aspect, j.camera ? &*j.camera : nullptr, flipX);
            if (!p)
                continue;
            if (!latched.count(t.id) && !std::any_of(j.zones.begin(), j.zones.end(),
                                                     [&](const auto &zones) { return blocks(zones, *p, aspect); }))
                continue;
            latched.insert(t.id);
            blocked.insert(t.id);
            auto [it, fresh] = contacts.try_emplace(t.id, Contact{t, j.clock, {}});
            auto &c = it->second;
            c.touch = t;
            if (!fresh && c.end) {
                c.began = j.clock;
                c.end.reset();
            }
        }
        for (auto i = latched.begin(); i != latched.end();)
            if (!present.count(*i))
                i = latched.erase(i);
            else
                ++i;
        for (auto it = contacts.begin(); it != contacts.end();) {
            auto &c = it->second;
            if (!blocked.count(it->first) && !c.end)
                c.end = j.clock;
            if (c.end && j.clock - *c.end > maxRelease)
                it = contacts.erase(it);
            else
                ++it;
        }
        for (double release : releases) {
            gpu::Frame f;
            f.time = j.clock + offset;
            for (const auto &kv : contacts) {
                const auto &c = kv.second;
                double age = j.clock - c.end.value_or(c.began);
                if (c.end && age > release)
                    continue;
                f.touches.push_back({c.touch.u, c.touch.v, age, c.end ? 0. : 1.});
                if (f.touches.size() == 32)
                    break;
            }
            j.frames.push_back(std::move(f));
        }
    }
    void drain() {
        MaskScratch scratch;
        for (;;) {
            std::unique_ptr<Job> job;
            {
                std::lock_guard guard(lock);
                job = std::move(pending);
                if (!job) {
                    running = false;
                    return;
                }
            }
            auto &j = *job;
            auto snap = std::make_shared<FeedSnapshot>();
            snap->chartSeconds = j.clock;
            snap->viewport = j.size;
            float aspect = float(j.size.first) / j.size.second;
            if (cachedEpoch != j.epoch || cachedCamera != j.camera || cached.size() != skins.size()) {
                cached.clear();
                cached.resize(skins.size());
                cachedEpoch = j.epoch;
                cachedCamera = j.camera;
            }
            size_t pixels = 0;
            for (size_t i = 0; i < skins.size(); ++i) {
                {
                    std::lock_guard guard(lock);
                    if (epoch != j.epoch)
                        break;
                }
                try {
                    const auto &graph = skins[i].graph;
                    gpu::validateSize(graph, j.size);
                    auto [w, h] = graph.mask.dims(j.size);
                    if (pixels + size_t(w) * h > 16u * 1024 * 1024)
                        break; // 64 MiB/snapshot
                    auto &zones = j.zones[sourceIndex[i]];
                    auto &entry = cached[i];
                    auto mask = entry.bytes.lock();
                    if (!mask || !entry.matches(zones)) {
                        auto fresh = std::make_shared<Mask>();
                        rasterize(zones, aspect, int(w), int(h), j.camera ? &*j.camera : nullptr, scratch, *fresh);
                        // Touch hit-testing unmirrors displayed UV. Present the same
                        // discrete mask in displayed order, after any camera projection.
                        if (j.flipX)
                            for (unsigned y = 0; y < h; ++y) {
                                auto row = fresh->rgba.data() + size_t(y) * w * 4;
                                for (unsigned x = 0; x < w / 2; ++x)
                                    std::swap_ranges(row + 4*x, row + 4*x + 4, row + 4*(w-1-x));
                            }
                        mask = std::move(fresh);
                        entry.zones = std::move(zones);
                        entry.bytes = mask;
                    }
                    snap->layers.emplace_back(i, std::move(mask), std::move(j.frames[i]));
                    pixels += size_t(w) * h;
                } catch (const std::exception &) {
                    break;
                }
            }
            if (snap->layers.size() != skins.size())
                snap.reset(); // presenter requires complete ordered input
            else
                for (const auto &l : snap->layers)
                    snap->presenterFrames.push_back({&l.frame, &l.mask});
            std::shared_ptr<const FeedSnapshot> old;
            {
                std::lock_guard guard(lock);
                if (epoch == j.epoch) {
                    old = std::move(published);
                    published = std::move(snap);
                }
            }
        }
    }
};

void FrameFeed::preload(NSString *folder, NSString *bundle, Completion completion) {
    folder = [folder copy];
    bundle = [bundle copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      @autoreleasepool {
          Ptr result;
          NSError *error = nil;
          try {
              auto state = std::make_shared<State>();
              state->load(folder, bundle);
              result = Ptr(new FrameFeed(std::move(state)));
          } catch (const std::exception &e) {
              error = [NSError errorWithDomain:@"PMNoiseFrameFeed"
                                          code:1
                                      userInfo:@{
                                          NSLocalizedDescriptionKey : [NSString stringWithUTF8String:e.what()]
                                              ?: @"Cannot load noise chart"
                                      }];
          }
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion)
                completion(result, error);
          });
      }
    });
}
const std::vector<gpu::InstalledSkin> &FrameFeed::skins() const { return state->skins; }
bool FrameFeed::needsProjection() const {return state->chart.needsProjection;}
void FrameFeed::invalidate() {
    auto &s = *state;
    s.clock.reset();
    s.contacts.clear();
    s.latched.clear();
    std::lock_guard guard(s.lock);
    ++s.epoch;
    s.pending.reset();
    s.published.reset();
}
void FrameFeed::teardown() {
    state->stopped = true;
    invalidate();
}
void FrameFeed::tick(double t, int w, int h, const std::vector<DownTouch> &down, const Projection *camera,
                     bool flipX) {
    auto &s = *state;
    if (s.stopped || s.skins.empty())
        return;
    if (!std::isfinite(t) || w <= 0 || h <= 0 || w > 4096 || h > 4096 || (s.chart.needsProjection && !camera) ||
        (camera && !std::all_of(camera->begin(), camera->end(), [](float x) { return std::isfinite(x); }))) {
        invalidate();
        return;
    }
    gpu::Size size{unsigned(w), unsigned(h)};
    if (s.clock && (t < *s.clock || s.viewport != size || flipX != s.mirrored))
        invalidate();
    s.clock = t;
    s.viewport = size;
    s.mirrored = flipX;
    auto job = std::make_unique<Job>();
    job->clock = t;
    job->size = size;
    job->flipX = flipX;
    if (camera)
        job->camera = *camera;
    float aspect = float(w) / h;
    job->zones.resize(s.chart.layers.size());
    for (size_t i = 0; i < job->zones.size(); ++i)
        sample(s.chart.layers[i], t, aspect, job->zones[i]);
    s.sampleTouches(*job, down, aspect, flipX);
    {
        std::lock_guard guard(s.lock);
        job->epoch = s.epoch;
        s.pending = std::move(job);
        if (s.running)
            return;
        s.running = true;
    }
    auto owner = state;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      owner->drain();
    });
}
std::shared_ptr<const FeedSnapshot> FrameFeed::latest() const {
    std::unique_lock guard(state->lock, std::try_to_lock);
    return guard ? state->published : nullptr;
}
} // namespace pmnoise
