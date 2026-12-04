// Resolve the current game camera, not an assumed always-present editor preview.
// Camera, mirror and touch failures are independent of the compiled skin session.
struct NoiseUnityTouch {int finger;V2 position,raw,delta;float dt;int taps,phase,type;float pressure,maxPressure,radius,variance,altitude,azimuth;};
static_assert(sizeof(NoiseUnityTouch)==68,"4.0.4 UnityEngine.Touch size");
bool noiseMirrored=false,noiseTouchWarned=false,noiseViewWarned=false;
PMNoiseView noiseView(Runtime &r,P level){
 auto fromCamera=[&](P cam,PMNoiseView &out){
  if(!r.alive(cam))return false;
  Rect v=r.unbox<Rect>(r.call(cam,"get_rect"));double aspect=r.unbox<float>(r.call(cam,"get_aspect"));
  if(!(v.w>0&&v.h>0&&aspect>0&&std::isfinite(v.x+v.y+v.w+v.h)&&std::isfinite(aspect)))return false;
  double fit=v.w*std::min(1.,(16./9.)/aspect);out={v.x+(v.w-fit)*.5,v.y,fit,v.h};return true;
 };
 PMNoiseView result;
 try{P preview=level?r.get<P>(level,"previewElementUpdateControl"):nullptr;
  if(preview && fromCamera(r.get<P>(preview,"previewCam"),result))return result;
 }catch(const std::exception&){} // not every Level owns a usable preview camera
 try{if(fromCamera(r.stat(r.type("UnityEngine","Camera"),"get_main"),result))return result;}catch(const std::exception&){}
 if(!noiseViewWarned){noiseViewWarned=true;logf("RPEN camera unavailable; using the fitted drawable viewport until camera is ready");}
 return PMHUDNoiseFallbackView();
}
void primeNoise(Runtime &r,P level){
 noiseMirrored=false;noiseTouchWarned=false;noiseViewWarned=false;if(!PMHUDNoiseTracking())return;
 try{if(P start=r.get<P>(r.mainGame(),"levelStartInfo"))noiseMirrored=r.get<bool>(start,"<mirror>k__BackingField");}
 catch(const std::exception&e){logf("RPEN mirror: %s",e.what());}
 PMHUDNoiseView(noiseView(r,level));
}
void updateNoise(Runtime &r,P progress,double seconds){
 if(!PMHUDNoiseTracking())return;
 auto v=noiseView(r,target(r,videoLevel));bool play=r.get<bool>(progress,"isPlaying");
 std::vector<pmnoise::DownTouch> down;
 if(play&&v.w>0&&v.h>0)try{
  P input=r.type("UnityEngine","Input");int n=r.unbox<int>(r.stat(input,"get_touchCount"));
  if(n>0){P screen=r.type("UnityEngine","Screen");double w=r.unbox<int>(r.stat(screen,"get_width")),h=r.unbox<int>(r.stat(screen,"get_height"));
   for(int i=0;w>0&&h>0&&i<std::min(n,32);++i){auto t=r.unbox<NoiseUnityTouch>(r.stat(input,"GetTouch",{"System.Int32"},{&i}));
    if(t.phase<0||t.phase>2)continue;
    double u=(t.position.x/w-v.x)/v.w, y=(t.position.y/h-v.y)/v.h;
    if(std::isfinite(u)&&std::isfinite(y))down.push_back({uint64_t(uint32_t(t.finger)),u,y});
   }
  }
 }catch(const std::exception &e){down.clear();if(!noiseTouchWarned){noiseTouchWarned=true;logf("RPEN touch unavailable this frame: %s",e.what());}}
 PMHUDNoiseTick(std::max(0.,seconds),play,noiseMirrored,v,down);
}
