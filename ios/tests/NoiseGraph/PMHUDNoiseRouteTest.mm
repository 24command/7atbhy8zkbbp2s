#import "../../PhiMod/Sources/PMHUDNoise.h"
#import "../../PhiMod/Sources/PMDiagnostics.h"
#include "PMPresenterSmoke.hpp"
#include <chrono>
#include <cmath>
#include <cstring>
#include <iostream>

// A physical Metal texture with a controllable layer/size, not a screen capture.
// Unity's present selector is not installed on the macOS test host.
@interface PMTestDrawable : NSObject
@property(nonatomic,strong) CAMetalLayer *layer;
@property(nonatomic,strong) id<MTLTexture> texture;
@end
@implementation PMTestDrawable
@end
static bool encoded=false;
void PMDiagnosticsWrite(const char *s){std::cerr<<s<<'\n';if(std::strstr(s,"encoded first frame"))encoded=true;}
static void pump(){[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];}
int main(int argc,char **argv){@autoreleasepool{try{
    using namespace smoke;
    if(argc!=2)throw std::runtime_error("fixture directory required");auto device=MTLCreateSystemDefaultDevice();if(!device)return 77;
    auto d=[PMTestDrawable new];d.layer=[CAMetalLayer layer];d.layer.device=device;d.layer.frame=CGRectMake(0,0,W,H);d.layer.drawableSize=CGSizeMake(W,H);
    d.layer.pixelFormat=MTLPixelFormatBGRA8Unorm;d.layer.framebufferOnly=NO;
    auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.usage=MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget;d.texture=[device newTextureWithDescriptor:td];
    auto queue=[device newCommandQueue];NSString *root=[NSString stringWithUTF8String:argv[1]];
    auto limit=std::chrono::steady_clock::now()+std::chrono::seconds(40);
    PMHUDNoiseBegin(root,d.layer);PMHUDNoiseClear(); // supersede an in-flight load
    PMHUDNoiseBegin(root,d.layer);
    auto fallback=PMHUDNoiseFallbackView();double cap=std::min(1.,(16./9.)*H/W);
    if(std::abs(fallback.w-cap)>1e-8||std::abs(fallback.x-(1-cap)/2)>1e-8||fallback.h!=1)throw std::runtime_error("missing-camera fitted view");
    PMNoiseView v{double(X)/W,double(H-Y-h)/H,double(w)/W,double(h)/H};PMHUDNoiseView(v);
    while(PMHUDNoisePreparing() && std::chrono::steady_clock::now()<limit)pump();
    if(PMHUDNoisePreparing()||!PMHUDNoiseTracking())throw std::runtime_error("cold load did not initialize correctly");
    std::array<Pixel,W*H> base{},out{};for(unsigned y=0;y<H;++y)for(unsigned x=0;x<W;++x){auto c=(x==hudX&&y==hudY)?hud(0):scene(0,x,y);std::swap(c[0],c[2]);base[y*W+x]=c;}
    auto draw=[&](){[d.texture replaceRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0 withBytes:base.data() bytesPerRow:4*W];
        auto buf=[queue commandBuffer];PMHUDNoiseRender(buf,(id<CAMetalDrawable>)d);
        auto b=[device newBufferWithLength:H*256 options:MTLResourceStorageModeShared];auto c=[buf blitCommandEncoder];
        [c copyFromTexture:d.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(W,H,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256*H];
        [c endEncoding];[buf commit];[buf waitUntilCompleted];if(buf.error)throw std::runtime_error(buf.error.localizedDescription.UTF8String);
        for(unsigned y=0;y<H;++y)std::memcpy(out.data()+y*W,(const char*)b.contents+y*256,4*W);
    };
    PMHUDNoiseTick(.25,true,false,v,{{17,.25,.25},{8,.75,.75}});
    while(!encoded && std::chrono::steady_clock::now()<limit){pump();draw();}
    if(!encoded)throw std::runtime_error("no live composed frame");
    for(unsigned y=0;y<H;++y)for(unsigned x=0;x<W;++x){auto c=out[y*W+x];std::swap(c[0],c[2]);check(0,x,y,c);}
    PMHUDNoiseTick(.25,false,false,v,{});draw();if(out!=base)throw std::runtime_error("stale effect on pause");
    PMHUDNoiseClear();draw();if(PMHUDNoiseTracking()||out!=base)throw std::runtime_error("stale effect after teardown");
    std::cout<<"PASS live route: superseded preload, composed HUD, camera rect, pause and teardown\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 1;} }}
