#pragma once
#import <QuartzCore/CAMetalLayer.h>
#include "../NoiseGraph/PMNoiseFrameFeed.hpp"

// Main thread: session owns a single installed chart. View is normalized, in
// Unity bottom-left coordinates, and may change with rotation/camera layout.
struct PMNoiseView { double x=0,y=0,w=1,h=1; };
void PMHUDNoiseBegin(NSString *folder, CAMetalLayer *layer);
void PMHUDNoiseClear();
bool PMHUDNoiseTracking();
bool PMHUDNoisePreparing();
PMNoiseView PMHUDNoiseFallbackView();
void PMHUDNoiseView(PMNoiseView view);
void PMHUDNoiseTick(double chartSeconds, bool playing, bool flipX, PMNoiseView view,
                    const std::vector<pmnoise::DownTouch>& touches);
// Render thread only; before extra.json on the same uncommitted command buffer.
void PMHUDNoiseRender(id<MTLCommandBuffer> buffer, id<CAMetalDrawable> drawable);
