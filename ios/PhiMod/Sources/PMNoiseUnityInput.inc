// The mask and the user's fingers share the same bottom-left Unity camera rect.
// No input is consumed here. All managed objects are read on the gameplay thread;
// the render thread receives only POD coordinates and immutable mask snapshots.
struct NoiseUnityTouch {int finger;V2 position,raw,delta;float dt;int taps,phase,type;float pressure,maxPressure,radius,variance,altitude,azimuth;};
static_assert(sizeof(NoiseUnityTouch)==68,"4.0.4 UnityEngine.Touch size");
bool noiseMirrored=false,noiseInputFault=false;
PMNoiseView noiseView(Runtime &r,P level){
 P preview=level?r.get<P>(level,"previewElementUpdateControl"):nullptr;
 P cam=preview?r.get<P>(preview,"previewCam"):nullptr;
 if(!cam)return {0,0,0,0};
  Rect v=r.unbox<Rect>(r.call(cam,"get_rect"));double aspect=r.unbox<float>(r.call(cam,"get_aspect"));
 if(!(aspect>0)||!std::isfinite(aspect))return {0,0,0,0};
 // 4.0.4 uses the whole parent height, but caps the playfield at 16:9 on wide phones.
 double fitted=v.w*std::min(1.,(16./9.)/aspect);return {v.x+(v.w-fitted)*.5,v.y,fitted,v.h};
}
void primeNoise(Runtime &r,P level){
 noiseInputFault=false;noiseMirrored=false;if(!PMHUDNoiseTracking())return;
 if(P start=r.get<P>(r.mainGame(),"levelStartInfo"))noiseMirrored=r.get<bool>(start,"<mirror>k__BackingField");
 PMHUDNoiseView(noiseView(r,level));
}
void updateNoise(Runtime &r,P progress,double seconds){
 if(!PMHUDNoiseTracking()||noiseInputFault)return;
 try {
  auto v=noiseView(r,target(r,videoLevel));bool play=r.get<bool>(progress,"isPlaying");
  std::vector<pmnoise::DownTouch> down;
  if(play&&v.w>0&&v.h>0){
   P input=r.type("UnityEngine","Input");int n=r.unbox<int>(r.stat(input,"get_touchCount"));
   if(n>0){P screen=r.type("UnityEngine","Screen");double w=r.unbox<int>(r.stat(screen,"get_width")),h=r.unbox<int>(r.stat(screen,"get_height"));
    for(int i=0;w>0&&h>0&&i<std::min(n,32);++i){auto t=r.unbox<NoiseUnityTouch>(r.stat(input,"GetTouch",{"System.Int32"},{&i}));
     if(t.phase<0||t.phase>2)continue; // Began, Moved, Stationary; release managed in chart time.
     double u=(t.position.x/w-v.x)/v.w, y=(t.position.y/h-v.y)/v.h;
     if(std::isfinite(u)&&std::isfinite(y))down.push_back({uint64_t(uint32_t(t.finger)),u,y});
    }
   }
  }
  PMHUDNoiseTick(std::max(0.,seconds),play,noiseMirrored,v,down);
 }catch(const std::exception &e){noiseInputFault=true;PMHUDNoiseClear();logf("RPEN input disabled for current chart: %s",e.what());}
}
