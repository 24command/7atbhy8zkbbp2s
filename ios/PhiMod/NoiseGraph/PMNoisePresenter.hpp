#pragma once
#include "PMNoiseInstalled.hpp"

namespace pmnoise { struct Mask; }
namespace pmnoise::gpu {
struct Presenter;
using PresenterSession = std::shared_ptr<Presenter>;
struct PresenterRect {
    unsigned x, y, width, height; // physical drawable pixels, top-left origin
};
struct PresenterLayerFrame {
    const Frame *frame;
    const pmnoise::Mask *mask; // bottom-first, tightly packed RGBA8 (PMNoiseMask.hpp)
};
// CPU preload. Three submissions share one GPU scratch set on a single classic
// MTLCommandQueue; each has a dedicated mask upload buffer. Reprepare on
// viewport size, format, device, queue or skin changes, not rect origin changes.
// Requires 1..32 supported layers, BGRA8/RGBA8 unorm or sRGB, and <=256 MiB
// of nominal resource payload (graph scratch, masks, upload ring, decoded assets;
// excludes driver overhead). Graph sees display bytes, without an sRGB roundtrip.
PresenterSession preparePresenter(id<MTLDevice> device, Size viewportSize, MTLPixelFormat drawableFormat,
                                  const std::vector<InstalledSkin> &orderedSkins);
// Call between encoders after Unity stores/resolves the scene INCLUDING HUD,
// before active global extras, present and commit, all on the presenting CB.
// Pass the stored 2D drawable texture (framebufferOnly=NO); no drawable view,
// queue submission or fence required. Frames are borrowed only until return.
// True: composite encoded. False: busy, no commands emitted. Invalid input,
// allocation or encoder failure throws; no drawable write before final blit.
// First submission binds the session to cb.commandQueue. Submit in display
// order. False on ring full, duplicate CB, or concurrent CPU encode; a queue
// change requires a new session. Never wait/retry a busy frame.
bool encodePresenter(const PresenterSession &session, id<MTLCommandBuffer> cb, id<MTLTexture> drawable,
                     PresenterRect rect, const std::vector<PresenterLayerFrame> &orderedFrames);
} // namespace pmnoise::gpu
