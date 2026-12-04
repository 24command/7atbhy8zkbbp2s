#pragma once
#import <Metal/Metal.h>
#include "PMNoiseImage.hpp"
namespace pmnoise::gpu {
struct MetalSlot;
using Slot = std::shared_ptr<MetalSlot>;
using ReadBytes = std::function<std::vector<uint8_t>(const std::string &)>;
// Prepare once per layer/viewport/frame-in-flight slot, away from draw time.
// readImage receives root-relative paths and returns original PNG bytes.
Slot prepareMetal(id<MTLDevice>, Graph, Size viewport, const ReadBytes &readImage);
// Call between encoders on a not-yet-committed command buffer. Inputs must be
// separate, stored, resolved 2D shader-readable textures in protocol row order:
// chart = viewport only; mask = R8/RGBA8 byte-packed red, mask.dims(viewport).
// Decode mask bits 0/1 active +/-; 2/3 non-active +/-; 4/5 ready non-active +/-.
// Returns a viewport-sized offscreen texture. Consume it on this same command
// buffer before commit. Never writes chart/mask, opens a drawable or commits.
// Throws if busy: use another prepared slot or fall back to the input chart.
id<MTLTexture> encode(const Slot &, id<MTLCommandBuffer>, id<MTLTexture> chart, id<MTLTexture> mask,
                      const Frame &);
// Ordered slots are distinct from offline slots: their private GPU scratch can
// be reused on overlapping submissions to exactly ONE classic MTLCommandQueue.
// Bind on first encode. Call serially on the CPU; consume output on that CB
// before any subsequent use of the slot on that CB. Caller bounds submissions,
// provides tracked inputs, and must not CPU-overwrite inputs in GPU use.
struct OrderedMetalSlot;
using OrderedSlot = std::shared_ptr<OrderedMetalSlot>;
OrderedSlot prepareOrderedMetal(id<MTLDevice>, Graph, Size viewport, const ReadBytes &);
id<MTLTexture> encodeOrdered(const OrderedSlot &, id<MTLCommandBuffer>, id<MTLTexture> chart,
                             id<MTLTexture> mask, const Frame &);
} // namespace pmnoise::gpu
