#import "PMHUDNoise.h"
#import "PMDiagnostics.h"
#include "../NoiseGraph/PMNoisePresenter.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>

namespace {
using namespace pmnoise::gpu;
struct Layout {
    PresenterRect rect{};
    unsigned width=0,height=0; MTLPixelFormat format=MTLPixelFormatInvalid;
    bool sameSize(const Layout &b) const {return rect.width==b.rect.width && rect.height==b.rect.height && format==b.format;}
    bool operator==(const Layout &b) const {return sameSize(b)&&rect.x==b.rect.x&&rect.y==b.rect.y&&width==b.width&&height==b.height;}
};
struct Prepared { Layout layout; PresenterSession presenter; };
struct Route {
    CAMetalLayer *layer=nil; std::atomic<bool> live{true},drawing{false},pending{true},first{true};
    std::atomic<unsigned> ticket{0}; std::shared_ptr<pmnoise::FrameFeed> feed;
    std::shared_ptr<Layout> layout; std::shared_ptr<Prepared> prepared;
    // Main thread only, including the completions of both preload phases.
    bool compiling=false,wasPlaying=false, requested=false; Layout request{};
    PMNoiseView view{}; double last=0,wall=0;
};
std::shared_ptr<Route> route;
dispatch_queue_t buildQueue(){static dispatch_queue_t q=dispatch_queue_create("phimod.rpen.presenter",DISPATCH_QUEUE_SERIAL);return q;}
void message(NSString *m){PMDiagnosticsWrite(m.UTF8String);}
void update(const std::shared_ptr<Route>& s);
void schedule(std::shared_ptr<Route> s,Layout shape){
    auto feed=std::atomic_load(&s->feed); if(!feed || s->compiling || (s->requested && s->request.sameSize(shape)))return;
    s->request=shape; s->requested=true; s->compiling=true; unsigned ticket=++s->ticket;
    auto dev=s->layer.device;
    dispatch_async(buildQueue(),^{ @autoreleasepool {
        if(!s->live.load())return;
        std::shared_ptr<Prepared> ready; NSString *error=nil;
        @try {try {
            auto p=preparePresenter(dev,{shape.rect.width,shape.rect.height},shape.format,feed->skins());
            ready=std::make_shared<Prepared>(Prepared{shape,std::move(p)});
        }catch(const std::exception&e){error=@(e.what());}} @catch(NSException *e){error=e.reason;}
        dispatch_async(dispatch_get_main_queue(),^{
            if(!s->live.load()||s->ticket!=ticket)return;
            s->compiling=false;
            auto latest=std::atomic_load(&s->layout);
            if(latest && latest->sameSize(shape)){
                std::atomic_store(&s->prepared,ready); s->pending=false;
                if(error)message([@"RPEN final HUD presenter unavailable: " stringByAppendingString:error]);
                else message([NSString stringWithFormat:@"RPEN final HUD ready: %u x %u, %zu layer(s)",shape.rect.width,shape.rect.height,feed->skins().size()]);
            }else if(latest) schedule(s,*latest);
            else s->pending=false;
        });
    }});
}
void update(const std::shared_ptr<Route>& s){
    CGSize z=s->layer.drawableSize; auto v=s->view; auto clamp=[](double x){return std::clamp(x,0.,1.);};
    if(!(z.width>0&&z.height>0&&z.width<=32768&&z.height<=32768&&v.w>0&&v.h>0&&
         std::isfinite(v.x+v.y+v.w+v.h))){s->drawing=false;s->pending=false;std::atomic_store(&s->layout,std::shared_ptr<Layout>{});return;}
    unsigned w=unsigned(std::lround(z.width)),h=unsigned(std::lround(z.height));
    unsigned x=std::lround(clamp(v.x)*w), y=std::lround(clamp(1-v.y-v.h)*h),
             x1=std::lround(clamp(v.x+v.w)*w), y1=std::lround(clamp(1-v.y)*h);
    if(x1<=x||y1<=y){s->drawing=false;s->pending=false;std::atomic_store(&s->layout,std::shared_ptr<Layout>{});return;}
    Layout shape{{x,y,x1-x,y1-y},w,h,s->layer.pixelFormat};auto old=std::atomic_load(&s->layout);
    if(!old||!(*old==shape)){std::atomic_store(&s->layout,std::make_shared<Layout>(shape));
        if(auto feed=std::atomic_load(&s->feed))feed->invalidate();}
    schedule(s,shape);
}
}
void PMHUDNoiseClear(){ auto s=std::atomic_exchange(&route,std::shared_ptr<Route>{});if(!s)return;
    s->live=false;s->drawing=false;++s->ticket; if(auto f=std::atomic_load(&s->feed))f->teardown(); }
bool PMHUDNoiseTracking(){auto s=std::atomic_load(&route);return s&&s->live;}
bool PMHUDNoisePreparing(){auto s=std::atomic_load(&route);return s&&s->live&&s->pending;}
void PMHUDNoiseBegin(NSString *folder,CAMetalLayer *layer){
    auto s=std::make_shared<Route>();s->layer=layer;std::atomic_store(&route,s);update(s);
    pmnoise::FrameFeed::preload(folder,nil,[s](auto f,NSError *e){
        if(!s->live.load()){if(f)f->teardown();return;}
        if(!f||f->skins().empty()){s->live=false;s->pending=false;
            message([@"RPEN final HUD: " stringByAppendingString:e.localizedDescription?:@"no supported skin layers"]);return;}
        if(f->needsProjection()){s->live=false;s->pending=false;f->teardown();
            message(@"RPEN final HUD: missing spatial-camera projection; global extras remain active");return;}
        std::atomic_store(&s->feed,f);update(s);
    });
}
PMNoiseView PMHUDNoiseFallbackView(){
    auto s=std::atomic_load(&route);if(!s)return {0,0,0,0};
    CGSize z=s->layer.drawableSize;if(!(z.width>0&&z.height>0))return {0,0,0,0};
    double w=std::min(1.,(16./9.)*z.height/z.width);return {(1-w)*.5,0,w,1};
}
void PMHUDNoiseView(PMNoiseView view){if(auto s=std::atomic_load(&route)){s->view=view;update(s);}}
void PMHUDNoiseTick(double now,bool playing,bool flipX,PMNoiseView view,const std::vector<pmnoise::DownTouch>&down){
    auto s=std::atomic_load(&route);if(!s||!s->live)return;
    s->view=view;update(s);auto f=std::atomic_load(&s->feed);if(!f)return;
    auto layout=std::atomic_load(&s->layout);if(!playing||!layout||!std::isfinite(now)){
        s->drawing=false;if(s->wasPlaying)f->invalidate();s->wasPlaying=false;return;
    }
    double wall=CACurrentMediaTime();if(!s->wasPlaying||now<s->last || now-s->last>std::max(.25,4*(wall-s->wall)))f->invalidate();
    s->wasPlaying=true;s->last=now;s->wall=wall;
    f->tick(now,(int)layout->rect.width,(int)layout->rect.height,down,nullptr,flipX);s->drawing=true;
}
void PMHUDNoiseRender(id<MTLCommandBuffer> cb,id<CAMetalDrawable> drawable){
    auto s=std::atomic_load(&route);if(!s||!s->drawing||!s->live||s->layer!=drawable.layer)return;
    auto p=std::atomic_load(&s->prepared);auto layout=std::atomic_load(&s->layout);auto tex=drawable.texture;
    if(!p||!layout||!layout->sameSize(p->layout)||layout->width!=tex.width||layout->height!=tex.height||layout->format!=tex.pixelFormat)return;
    auto f=std::atomic_load(&s->feed);auto shot=f?f->latest():nullptr;
    if(!shot||shot->viewport!=pmnoise::gpu::Size{layout->rect.width,layout->rect.height}||shot->layers.size()!=f->skins().size())return;
    @try {try {
        if(encodePresenter(p->presenter,cb,tex,layout->rect,shot->presenterFrames) && s->first.exchange(false)){
            message(@"RPEN final HUD: encoded first frame before extra.json");
            [cb addCompletedHandler:^(id<MTLCommandBuffer> done){
                if(done.error)message([NSString stringWithFormat:@"RPEN first frame failed on GPU: %@",done.error]);
                else message(@"RPEN first frame completed on GPU");
            }];
        }
    }catch(const std::exception &e){s->live=false;message([NSString stringWithFormat:@"RPEN final HUD disabled for this song: %s",e.what()]);}}
    @catch(NSException *e){s->live=false;message([@"RPEN final HUD disabled: " stringByAppendingString:e.reason?:@"Metal exception"]);}
}
