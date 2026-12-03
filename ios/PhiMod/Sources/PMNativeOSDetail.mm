#include "PMNativeOSDetail.hpp"
#include "PMNativeOSDetailPresentation.hpp"
#import "PMNativeOSMojibake.h"
#import <ImageIO/ImageIO.h>
#import "PMDiagnostics.h"
#include <algorithm>
#include <cmath>
#include <chrono>
#include <memory>

namespace pmnativedetail {
namespace {
struct Root {
    Runtime &r; uint32_t h=0;
    explicit Root(Runtime &rt):r(rt){}
    ~Root(){if(h)r.gchandle_free(h);}
    Root(const Root&)=delete;
    P get() const {return h?r.gchandle_get_target(h):nullptr;}
    void set(P p){uint32_t next=p?r.gchandle_new(p,false):0;if(p&&!next)throw std::runtime_error("detail: GC handle");if(h)r.gchandle_free(h);h=next;}
};
struct TextSlot {
    Root target;
    presentation::Text text;
    NSString *display=nil,*original=nil;
    int byteCount=0;
    explicit TextSlot(Runtime &r):target(r){}
};
struct DifficultyLabel {
    Root target;
    NSString *original=nil;
    explicit DifficultyLabel(Runtime &r):target(r){}
};
struct Cover {
    Root texture,sprite;
    explicit Cover(Runtime &r):texture(r),sprite(r){}
    ~Cover(){
        // GC handles alone do not release Unity native texture storage.
        for(P object:{sprite.get(),texture.get()})if(object){
            @try{try{texture.r.stat(texture.r.type("UnityEngine","Object"),"Destroy",{"UnityEngine.Object"},{object});}
            catch(const std::exception &e){PMDiagnosticsWrite(e.what());}}
            @catch(NSException *e){PMDiagnosticsWrite(e.reason.UTF8String);}
        }
    }
};
struct SlotLock {
    Root grade,icon; bool wasEnabled=false;
    explicit SlotLock(Runtime &r):grade(r),icon(r){}
};
struct Visit {
    Style style; uint64_t id; Root root,controller,row,originalSongs,privateSongs;
    int selected=0,level=0; bool swapped=false,shown=false,narrow=false;
    presentation::Clock clock;
    std::vector<std::unique_ptr<TextSlot>> texts;
    std::vector<std::unique_ptr<DifficultyLabel>> difficultyLabels;
    std::vector<std::unique_ptr<SlotLock>> locks;
    std::map<std::string,std::unique_ptr<Cover>> covers;
    Root sourceEncoding,shiftJis,atObject;bool encodingTried=false;
    bool atHidden=false,atWasActive=false,coverOverride=false;
    NSString *difficultyOverride=nil;
    Visit(Runtime &r,Style s,uint64_t n):style(s),id(n),root(r),controller(r),row(r),originalSongs(r),privateSongs(r),sourceEncoding(r),shiftJis(r),atObject(r){}
};
std::unique_ptr<Visit> current;
uint64_t sequence=0;
void need(bool condition,const char *message){if(!condition)throw std::runtime_error(message);}
void warn(const char *msg){PMDiagnosticsWrite(msg);}
void setBool(Runtime &r,P o,const char *fn,bool b){r.call(o,fn,{"System.Boolean"},{&b});}
void active(Runtime &r,P obj,bool b){setBool(r,obj,"SetActive",b);}
P gameObject(Runtime &r,P c){return r.call(c,"get_gameObject");}
P member(Runtime &r,P owner,const char *key){P c=r.get<P>(owner,key);need(r.alive(c),key);return c;}
void within(Runtime &r,P root,P c){
    P top=r.call(root,"get_transform"),tr=r.call(c,"get_transform");
    need(tr==top||r.unbox<bool>(r.call(tr,"IsChildOf",{"UnityEngine.Transform"},{top})),"detail: dependency outside private root");
}
void label(Runtime &r,P c,NSString *s){r.call(c,"set_text",{"System.String"},{r.managedString(s?:@"")});}
NSString *stringOption(NSDictionary *dict,NSString *key){
    id value=dict[key];if(!value)return nil;
    need([value isKindOfClass:NSString.class],"detail: presentation string expected");
    need([value length]<=16384,"detail: presentation string too long");
    return [value copy];
}
std::vector<std::string> characters(NSString *string){
    // Keep surrogate pairs, combining sequences and emoji intact.
    std::vector<std::string> result;
    for(NSUInteger i=0;i<string.length;){
        NSRange range=[string rangeOfComposedCharacterSequenceAtIndex:i];
        result.emplace_back([[string substringWithRange:range] UTF8String]);i=NSMaxRange(range);
    }
    return result;
}
struct Options {
    std::array<presentation::Text,3> text;
    NSString *coverPath=nil,*difficulty=nil;
    NSData *coverData=nil;
    bool showAT=true;
};
Options options(NSDictionary *dict){
    need(!dict||[dict isKindOfClass:NSDictionary.class],"detail: presentation dictionary expected");
    Options o;o.coverPath=stringOption(dict,@"coverPath");o.difficulty=stringOption(dict,@"difficultyText");
    if(dict[@"showAT"]){need([dict[@"showAT"] isKindOfClass:NSNumber.class],"detail: showAT boolean expected");o.showAT=[dict[@"showAT"] boolValue];}
    if(dict[@"coverData"]){
        need([dict[@"coverData"] isKindOfClass:NSData.class],"detail: coverData must be NSData");
        o.coverData=dict[@"coverData"];
        need(o.coverPath.length&&o.coverData.length&&o.coverData.length<=32u*1024u*1024u,"detail: invalid prepared cover data/path");
    }
    NSArray *keys=@[@"title",@"composer",@"charter"];
    for(size_t i=0;i<3;++i){
        id value=dict[keys[i]];if(!value)continue;
        need([value isKindOfClass:NSDictionary.class],"detail: text dictionary expected");
        NSString *mode=stringOption(value,@"mode")?:@"normal";
        auto &text=o.text[i];
        if([mode isEqualToString:@"normal"])text.mode=presentation::Mode::normal;
        else if([mode isEqualToString:@"custom"])text.mode=presentation::Mode::custom;
        else if([mode isEqualToString:@"scramble"])text.mode=presentation::Mode::scramble;
        else need(false,"detail: unknown text mode");
        NSString *base=stringOption(value,@"text"),*alphabet=stringOption(value,@"characters");
        // Missing custom content preserves this native field; explicit empty string remains a valid override.
        if(text.mode==presentation::Mode::custom && !base)text.mode=presentation::Mode::normal;
        text.base=(base?:@"").UTF8String;
        text.length=characters(base).size();
        if(value[@"interval"]){
            need([value[@"interval"] isKindOfClass:NSNumber.class],"detail: interval number expected");
            text.interval=[value[@"interval"] doubleValue];
        }
        text.original=!alphabet;
        text.characters=characters(alphabet?:[NSString stringWithUTF8String:presentation::originalCharacters]);
        if(text.original)text.length=presentation::originalSourceLength;
        // An explicit alphabet uses text's grapheme length, or the native text's
        // length once bound. Empty alphabets are invalid, never silently replaced.
        need(!alphabet||!text.characters.empty(),"detail: empty scramble alphabet");
        need(std::isfinite(text.interval)&&text.interval>0&&text.characters.size()<=4096&&text.length<=4096,"detail: invalid text cadence/length");
    }
    return o;
}
P prepareCover(Runtime &r,Visit &v,NSString *path,NSData *prepared,P supplied){
    if(!path.length)return supplied;
    std::string key=path.UTF8String;
    auto found=v.covers.find(key);if(found!=v.covers.end())return found->second->sprite.get();
    // Same bounded ImageIO -> PNG -> Marshal/LoadImage/Sprite.Create upload path
    // as PMNativeOSMap. Only open/update reach here; never frame/tick work.
    NSData *data=prepared;
    if(!data){
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],nullptr);
    need(source,"detail: cover file unavailable");
    NSDictionary *opts=@{(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@2048,
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
    CGImageRef image=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)opts);CFRelease(source);
    need(image,"detail: cover decode failed");
    NSMutableData *encodedData=[NSMutableData data];
    CGImageDestinationRef destination=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)encodedData,CFSTR("public.png"),1,nullptr);
    if(destination)CGImageDestinationAddImage(destination,image,nullptr);
    bool encoded=destination&&CGImageDestinationFinalize(destination);
    if(destination)CFRelease(destination);CGImageRelease(image);
    need(encoded&&encodedData.length&&encodedData.length<=32u*1024u*1024u,"detail: cover encode failed");
    data=encodedData;
    }
    auto asset=std::make_unique<Cover>(r);
    asset->texture.set(r.object_new(r.type("UnityEngine","Texture2D")));
    need(asset->texture.get(),"detail: texture allocation failed");
    int width=2,height=2,format=4;bool mip=false,discardCPU=true;
    r.call(asset->texture.get(),".ctor",{"System.Int32","System.Int32","UnityEngine.TextureFormat","System.Boolean"},{&width,&height,&format,&mip});
    Root bytes(r);bytes.set(r.array_new(r.type("System","Byte"),data.length));need(bytes.get(),"detail: cover bytes allocation failed");
    int zero=0,count=int(data.length);const void *ptr=data.bytes;
    r.stat(r.type("System.Runtime.InteropServices","Marshal"),"copy_from_unmanaged",{"System.IntPtr","System.Int32","System.Array","System.Int32"},{&ptr,&zero,bytes.get(),&count});
    need(r.unbox<bool>(r.stat(r.type("UnityEngine","ImageConversion"),"LoadImage",{"UnityEngine.Texture2D","System.Byte[]","System.Boolean"},{asset->texture.get(),bytes.get(),&discardCPU})),"detail: Unity rejected cover");
    float rect[]={0,0,float(r.unbox<int>(r.call(asset->texture.get(),"get_width"))),float(r.unbox<int>(r.call(asset->texture.get(),"get_height")))};
    float pivot[]={.5f,.5f},ppu=100;
    asset->sprite.set(r.stat(r.type("UnityEngine","Sprite"),"Create",{"UnityEngine.Texture2D","UnityEngine.Rect","UnityEngine.Vector2","System.Single"},{asset->texture.get(),rect,pivot,&ppu}));
    need(asset->sprite.get(),"detail: cover sprite allocation failed");
    P result=asset->sprite.get();v.covers.emplace(key,std::move(asset));return result;
}
// Private 48px monochrome lock, rasterized once per detail visit, shared across slots.
P lockSprite(Runtime &r,Visit &v){
    static NSData *png=[[NSData alloc] initWithBase64EncodedString:@"iVBORw0KGgoAAAANSUhEUgAAADAAAAAwCAQAAAD9CzEMAAADI0lEQVR42rWYPYhcVRTHf/e+t5uFmLUIRHBFFmMgoFEs1CKmURFL24goVjam1cLOTkSLQAQlEBsbCwUbiWJIYRG0iKDNErARJaLGr8LdefPuz+Y6Hzvz3rw3s54pZubdc8//nnPu+Z97X5COEvIHICEdJwa7GS8Y7ntWIOlgAApqIHKC4xwD/uIGN9gFCtJCT2z/BKO45et+a+VYvvcd7xcxtltYZB7xnL9ls5W77jowqbrnG24sgmg3H9z0I1UHDpyU//5/5Yl2iOYcBCKBK5yhIlIAsMNPwFFOsg7UJNb4gUf4mdCY8EbsQnxL3bNW//FtT1nmseO+6k21dqB+lrV7hagQT6uVQ3XHh/PzOArH3V5Rh1bqS80QTQBRvKoOrP3FbXHNmJOO0TXxkNfVytofPWIYjXYAiOIpk8mh+qy4PqNTig9YmazUs/lJR4BSfEXdU7+bCMtsGD9Ud01+0BSk2FiBDwIJuExq0AoEPsnf9xHn76P5U2vg3jx6rXEJCbkOrAF3sYmZCjsATI4MWpmmGmmHdjNtTLr8aCeAFaVsYP9xPCNlJop5ZFJMkHoxrw2Vc3xKDGHUYP5mONNsxvLHiHFukUa9owUgktjgMW7jaA7g4xyenTbS3cq/1znL71zj1sx2nang0+64rNz0uf3kPUnXEdnmGzZzixw3+PaGOq6dAniSL6Y83kcQb2aCWE4G6ufTPsSpaMHJVvpYfDyA7UwxDXVQLS6dBTJs30Xt5msCYENdzLVQ9ljb2LDd/ewe70TgMk9xhksEXIUq5gen4GueBuBLCp6nbg1Ubw8E3iVwiHUKLnTh0f45OILUQM3h7pNiZz05xx3UJDZ4Lft0wAD38DGBxHmeYNgtA/0ajhwjAHd230P9chCoKAn9qr3sRQOJvYlGf8AAAdjifeTRPqHtB3A7L/TNXb8QmdvK/5aD0FN/jquyqtgOUK4MUDQDBODX7nf4uatP/DlNhOU+5y7yIuUKjbPgPZh6LzBzLnrZ2uXlfL66N15jI4mHeIbN7ow/WumAT7m6v9vN3pNjl1ccLRvZxS9D4tInI2fPsP8C9VpOzaVZW0UAAAAASUVORK5CYII=" options:0];
    return prepareCover(r,v,@":slot-lock",png,nullptr);
}
void bindLock(Runtime &r,Visit &v,P info){
    P grade=member(r,info,"difficulty");within(r,v.root.get(),grade);
    P parent=r.call(grade,"get_rectTransform"),sprite=lockSprite(r,v);
    v.locks.push_back(std::make_unique<SlotLock>(r));auto &lock=*v.locks.back();
    lock.wasEnabled=r.unbox<bool>(r.call(grade,"get_enabled"));lock.grade.set(grade);
    lock.icon.set(r.object_new(r.type("UnityEngine","GameObject")));P obj=lock.icon.get();
    r.call(obj,".ctor",{"System.String"},{r.string_new("PMDetailSlotLock")});active(r,obj,false);
    int layer=r.unbox<int>(r.call(gameObject(r,grade),"get_layer"));r.call(obj,"set_layer",{"System.Int32"},{&layer});
    auto add=[&](const char *ns,const char *name){return r.call(obj,"AddComponent",{"System.Type"},{r.type_get_object(r.class_get_type(r.type(ns,name)))});};
    P rect=add("UnityEngine","RectTransform");bool world=false;
    r.call(rect,"SetParent",{"UnityEngine.Transform","System.Boolean"},{parent,&world});
    float center[]={.5f,.5f},zero[]={0.f,0.f};
    for(const char *key:{"set_anchorMin","set_anchorMax","set_pivot"})r.call(rect,key,{"UnityEngine.Vector2"},{center});
    r.call(rect,"set_anchoredPosition",{"UnityEngine.Vector2"},{zero});
    struct Bounds {float x,y,w,h;};auto box=r.unbox<Bounds>(r.call(parent,"get_rect"));
    float side=float(r.unbox<int>(r.call(grade,"get_fontSize")));
    if(box.w>0)side=std::min(side,box.w);if(box.h>0)side=std::min(side,box.h);
    float size[]={side*.9f,side*.9f};r.call(rect,"set_sizeDelta",{"UnityEngine.Vector2"},{size});
    P image=add("UnityEngine.UI","Image");setBool(r,image,"set_raycastTarget",false);
    struct Tint {float r,g,b,a;};auto color=r.unbox<Tint>(r.call(grade,"get_color"));
    r.call(image,"set_color",{"UnityEngine.Color"},{&color});r.call(image,"set_sprite",{"UnityEngine.Sprite"},{sprite});
    setBool(r,grade,"set_enabled",false);active(r,obj,true);
}
void clearLocks(Runtime &r,Visit &v){
    for(auto &lock:v.locks){
        if(r.alive(lock->icon.get())){active(r,lock->icon.get(),false);r.stat(r.type("UnityEngine","Object"),"Destroy",{"UnityEngine.Object"},{lock->icon.get()});}
        if(r.alive(lock->grade.get()))setBool(r,lock->grade.get(),"set_enabled",lock->wasEnabled);
    }
    v.locks.clear();
}
void restoreAT(Runtime &r,Visit &v){
    if(v.atHidden&&r.alive(v.atObject.get()))active(r,v.atObject.get(),v.atWasActive);
    v.atHidden=false;v.atObject.set(nullptr);
}
void restorePresentation(Runtime &r,Visit &v){
    clearLocks(r,v);
    for(auto &entry:v.texts)if(r.alive(entry->target.get()))label(r,entry->target.get(),entry->original);
    for(auto &entry:v.difficultyLabels)if(r.alive(entry->target.get()))label(r,entry->target.get(),entry->original);
    restoreAT(r,v);
}
void bindPresentation(Runtime &r,Visit &v,const Options &o,unsigned lockedSlots){
    P c=v.controller.get();v.texts.clear();v.difficultyLabels.clear();v.difficultyOverride=o.difficulty;
    const char *c8[]={"songNameText","songArtistText","charterText"};
    const char *c9[]={"titleText","composerText"};
    for(size_t i=0;i<(v.style==Style::c8?3u:2u);++i){
        if(o.text[i].mode==presentation::Mode::normal)continue;
        auto entry=std::make_unique<TextSlot>(r);entry->target.set(member(r,c,v.style==Style::c8?c8[i]:c9[i]));
        within(r,v.root.get(),entry->target.get());entry->text=o.text[i];
        entry->original=[r.string(r.call(entry->target.get(),"get_text")) copy];
        auto &text=entry->text;text.random=v.id*3+i;
        if(text.mode==presentation::Mode::scramble){
            if(!text.original&&!text.length)text.length=characters(r.string(r.call(entry->target.get(),"get_text"))).size();
            text.validate();
            if(text.original){
                // The algorithm is original; a missing iOS managed code-page
                // provider must not prevent the native song panel from opening.
                if(!v.sourceEncoding.get()&&!v.encodingTried){
                    v.encodingTried=true;
                    try{v.sourceEncoding.set(r.stat(r.type("System.Text","Encoding"),"get_Default"));
                        v.shiftJis.set(r.stat(r.type("System.Text","Encoding"),"GetEncoding",{"System.String"},{r.managedString(@"Shift-JIS")}));}
                    catch(const std::exception &){v.sourceEncoding.set(nullptr);v.shiftJis.set(nullptr);warn("detail: using system Shift-JIS codec for original mojibake");}
                }
                entry->byteCount=presentation::originalByteCounts[i];
            }
        }
        v.texts.push_back(std::move(entry));
    }
    auto addDifficulty=[&](P owner,const char *key){
        P text=member(r,owner,key);within(r,v.root.get(),text);
        auto handle=std::make_unique<DifficultyLabel>(r);handle->target.set(text);
        handle->original=[r.string(r.call(text,"get_text")) copy];v.difficultyLabels.push_back(std::move(handle));
    };
    if(o.difficulty){
        if(v.style==Style::c8){addDifficulty(c,"difficulty");addDifficulty(c,"level");}
        P slider=member(r,c,"levelSliderController");
        addDifficulty(slider,"difficultyText");addDifficulty(slider,"levelText");
    }
    // dump.cs: LevelBarController.levelInfos is LevelInfo[]; LevelInfo is a
    // managed record (not a Component). Only its mainObject/Text are Unity objects.
    if(!o.difficulty&&o.showAT&&!lockedSlots)return;
    P bar=member(r,c,"levelBarController"),infos=r.get<P>(bar,"levelInfos");
    need(infos,"detail: missing native level infos");
    for(uintptr_t i=0;i<r.array_length(infos);++i){
        P info=r.arrayAt(infos,int(i));need(info,"detail: missing native level info");
        if(o.difficulty){addDifficulty(info,"difficulty");addDifficulty(info,"level");}
        if(i<4 && (lockedSlots & (1u<<i)) && (i!=3 || o.showAT)) bindLock(r,v,info);
        if(i==3&&!o.showAT){
            P tr=member(r,info,"mainObject");within(r,v.root.get(),tr);
            v.atObject.set(gameObject(r,tr));v.atWasActive=r.unbox<bool>(r.call(v.atObject.get(),"get_activeSelf"));
            v.atHidden=true;active(r,v.atObject.get(),false);
        }
    }
}
void present(Runtime &r,Visit &v,double elapsed,bool force=false){
    for(auto &entry:v.texts){
        auto &text=entry->text;
        if(text.render(elapsed,force)){
            NSString *value=[NSString stringWithUTF8String:text.shown.c_str()];
            if(entry->byteCount&&v.sourceEncoding.get()&&v.shiftJis.get()){
                Root bytes(r);bytes.set(r.call(v.sourceEncoding.get(),"GetBytes",{"System.String"},{r.managedString(value)}));
                int zero=0,count=entry->byteCount;
                need(bytes.get()&&r.array_length(bytes.get())>=uintptr_t(count),"detail: mojibake source encoding too short");
                value=r.string(r.call(v.shiftJis.get(),"GetString",{"System.Byte[]","System.Int32","System.Int32"},{bytes.get(),&zero,&count}));
            }
            else if(entry->byteCount)value=PMOSMojibake(value,entry->byteCount);
            entry->display=[value copy];
        }
        P target=entry->target.get();need(r.alive(target),"detail: text target unloaded");
        if(![r.string(r.call(target,"get_text")) isEqualToString:entry->display])label(r,target,entry->display);
    }
    // Reassert after native slider animation, without stopping it or changing
    // targetDifficulty/level, selector geometry, SongInfo, records or scoring.
    for(auto &target:v.difficultyLabels){
        need(r.alive(target->target.get()),"detail: difficulty target unloaded");
        if(![r.string(r.call(target->target.get(),"get_text")) isEqualToString:v.difficultyOverride])label(r,target->target.get(),v.difficultyOverride);
    }
    for(auto &lock:v.locks)if(r.unbox<bool>(r.call(lock->grade.get(),"get_enabled")))setBool(r,lock->grade.get(),"set_enabled",false);
    if(v.atHidden&&r.alive(v.atObject.get())&&r.unbox<bool>(r.call(v.atObject.get(),"get_activeSelf")))active(r,v.atObject.get(),false);
}
void validateRow(Runtime &r,P row,int slot){
    need(row&&r.object_get_class(row)==r.klass("SongSelectorItem")&&slot>=0&&slot<4,"detail: invalid row or slot");
    P song=r.get<P>(row,"songInfo");need(song&&r.string(r.get<P>(song,"songsId")).length,"detail: song identity missing");
    need(r.get<bool>(row,"visible")&&r.unbox<bool>(r.call(row,"get_Unlocked"))&&slot<r.unbox<int>(r.call(row,"get_PlayableLevelCount")),"detail: unavailable row/slot");
    for(const char *key:{"difficulty","levels","charter"}){P a=r.get<P>(song,key);need(a&&uintptr_t(slot)<r.array_length(a),key);}
    P records=r.get<P>(row,"records");need(records&&slot<r.count(records)&&r.at(records,slot),"detail: incomplete native records");
}
void inputsOff(Runtime &r,P root){
    // Not just a CanvasGroup: animation events may re-enable raycasts, and
    // uGUI Submit can target a Selectable without raycasting at all.
    for(auto spec: {std::pair<const char*,const char*>{"UnityEngine.UI","GraphicRaycaster"},{"UnityEngine.UI","Selectable"}}){
        P all=r.children(root,r.type(spec.first,spec.second));
        for(uintptr_t i=0;all&&i<r.array_length(all);++i)setBool(r,r.arrayAt(all,int(i)),"set_enabled",false);
    }
}
// Chrome sanitizes every WaveSource and WaveDisplay before the clone activates.
// Enable only this private graphic, after its serialized samples have been replaced.
void c8Waveform(Runtime &r, P root, P hint, NSData *samples) {
    P wave = member(r,hint,"waveDisplay");
    within(r,root,wave);
    P object = gameObject(r,wave);
    if (!samples.length) {
        active(r,object,false);
        return;
    }
    need(samples.length % sizeof(float) == 0 && samples.length / sizeof(float) <= INT32_MAX,
         "detail: invalid C8 waveform length");
    int count = int(samples.length / sizeof(float)), start = 0;
    Root data(r);
    data.set(r.array_new(r.type("System","Single"),count));
    need(data.get(),"detail: C8 waveform allocation failed");
    const void *source = samples.bytes;
    r.stat(r.type("System.Runtime.InteropServices","Marshal"),"copy_from_unmanaged",
           {"System.IntPtr","System.Int32","System.Array","System.Int32"},{&source,&start,data.get(),&count});
    r.put(wave,"data",data.get());
    setBool(r,wave,"set_raycastTarget",false);
    active(r,object,true);
    setBool(r,wave,"set_enabled",true);
    r.call(wave,"SetVerticesDirty");
}
void c8Speech(Runtime &r,P root,P hint,const Speech &s){
    P content=member(r,hint,"content");within(r,root,content);
    bool show=s.heading.length||s.transcript.length||s.seconds>0||s.waveform.length;
    active(r,content,show);
    c8Waveform(r,root,hint,s.waveform);
    for(const char *key:{"hintLB","hintC","lengthText","contentText"}){
        P c=member(r,hint,key);within(r,root,c);
        bool visible=false;
        if(!strcmp(key,"hintC")){visible=s.heading.length;label(r,c,s.heading);}
        if(!strcmp(key,"contentText")){visible=s.transcript.length;label(r,c,s.transcript);}
        if(!strcmp(key,"lengthText")){
            visible=show;int t=int(s.seconds);
            label(r,c,t<60?[NSString stringWithFormat:@"%d\"",t]:[NSString stringWithFormat:@"%d'%d\"",t/60,t%60]);
        }
        active(r,gameObject(r,c),visible);
    }
}
void bindC8(Runtime &r,Visit &v,P row,int slot,P provided){
    P c=v.controller.get(),song=r.get<P>(row,"songInfo"),list=v.privateSongs.get();int index=0;
    r.call(list,"set_Item",{"System.Int32","SongSelectorItem"},{&index,row});
    r.put(c,"selectedSong",index);r.put(c,"nowLevel",slot);
    for(auto pair:{std::pair<const char*,const char*>{"songNameText","songsName"},{"songArtistText","composer"},{"illustratorText","illustrator"}})
        label(r,member(r,c,pair.first),r.string(r.get<P>(song,pair.second)));
    label(r,member(r,c,"charterText"),r.string(r.arrayAt(r.get<P>(song,"charter"),slot)));
    P loader=member(r,c,"songCoverImage"),cover=r.get<P>(row,"coverAssetCode"),low=r.get<P>(row,"coverBlurAssetCode");
    need(r.string(cover).length,"detail: no cover key");r.call(loader,"CheckInitialized");
    if(provided){
        need(r.object_get_class(provided)==r.type("UnityEngine","Sprite")&&r.alive(provided),"detail: exact C8 cover sprite unavailable");
        // Disable only this disposable image loader. Its Image remains visible
        // and cannot be overwritten by a load from the former selector.
        setBool(r,loader,"set_enabled",false);
        r.call(member(r,loader,"_image"),"set_sprite",{"UnityEngine.Sprite"},{provided});
    }else{
        setBool(r,loader,"set_enabled",true);
        if(r.string(low).length)r.call(loader,"SetLowResImage",{"System.String"},{low});
        r.call(loader,"set_Code",{"System.String"},{cover});
    }
    bool jump=true;r.call(c,"UpdateInfo",{"System.Boolean"},{&jump});
    need(r.get<int>(c,"nowLevel")==slot,"detail: native difficulty changed");
}
// Native C9 Open schedules stock-ID cover loads. Never let those coroutines
// overwrite custom art on this disposable presentation controller.
void exactC9Cover(Runtime &r,P c,P row,P provided){
    NSString *code=r.string(r.get<P>(row,"coverAssetCode"));
    if(!provided&&![code hasPrefix:@"PM/"])return;
    P sprite=provided;
    if(!sprite){
        P loader=r.get<P>(row,"cover");
        if(r.alive(loader)&&[r.string(r.call(loader,"get_Code")) isEqualToString:code]&&r.get<bool>(loader,"loadImageOver")){
            P image=member(r,loader,"_image");sprite=r.call(image,"get_sprite");
        }
    }
    need(sprite&&r.object_get_class(sprite)==r.type("UnityEngine","Sprite")&&r.alive(sprite),"detail: exact C9 cover sprite not ready");
    for(const char *name:{"loadCoverImageCoroutine","loadDifferentCoverImageCoroutine"}){
        P job=r.get<P>(c,name);if(job){r.call(c,"StopCoroutine",{"UnityEngine.Coroutine"},{job});r.put<P>(c,name,nullptr);}
    }
    r.call(member(r,c,"songCoverImage"),"set_sprite",{"UnityEngine.Sprite"},{sprite});
}
void dispose(Runtime &r,Visit &v){
    clearLocks(r,v);
    P c=v.controller.get();if(!r.alive(c))return;
    if(v.style==Style::c9){if(v.shown)r.call(c,"Close");return;}
    // Restore the managed list before the coordinator destroys the private donor.
    if(v.swapped&&r.get<P>(c,"songs")==v.privateSongs.get()){
        r.put(c,"songs",v.originalSongs.get());r.put(c,"selectedSong",v.selected);r.put(c,"nowLevel",v.level);
    }
    if(v.shown)setBool(r,member(r,c,"songDetailCanvas"),"set_enabled",false);
}
void cleanup(Runtime &r,Visit &v){@try{try{dispose(r,v);}catch(const std::exception &e){warn(e.what());}}@catch(NSException *e){warn(e.reason.UTF8String);}}
}
P findDonor(Runtime &r,P root,Style style){
    if(!NSThread.isMainThread||!r.alive(root))return nullptr;
    const char *name=style==Style::c8?"Chapter8SelectMusicControl":"Chapter9SongDetailsControl";
    P all=r.children(root,r.klass(name));return all&&r.array_length(all)==1?r.arrayAt(all,0):nullptr;
}
uint64_t open(Runtime &r,Style style,P root,P row,int slot,const Speech &speech,bool narrow,P coverSprite,NSDictionary *presentation,unsigned lockedSlots){
    if(!NSThread.isMainThread||current||!std::isfinite(speech.seconds)||speech.seconds<0||speech.seconds>INT32_MAX)return 0;
    if(++sequence==0)++sequence; // token zero is reserved
    auto v=std::make_unique<Visit>(r,style,sequence);
    @try{try{
        Options config=options(presentation);
        validateRow(r,row,slot);P c=findDonor(r,root,style);need(r.alive(c),"detail: donor missing or ambiguous");
        need(r.unbox<bool>(r.call(root,"get_activeInHierarchy")),"detail: donor hierarchy is inactive");
        v->root.set(root);v->controller.set(c);v->row.set(row);v->narrow=narrow;
        coverSprite=prepareCover(r,*v,config.coverPath,config.coverData,coverSprite);
        if(style==Style::c9){
            for(const char *key:{"titleText","composerText","scoreText","accText","songCoverImage","levelBarController","levelSliderController","ratingDisplayController","animator","canvasGroup","illustrationSizeControl"})within(r,root,member(r,c,key));
            inputsOff(r,root);v->shown=true;r.call(c,"Open",{"SongSelectorItem","System.Int32","System.Boolean"},{row,&slot,&narrow});
            exactC9Cover(r,c,row,coverSprite);
        }else{
            // Host MUST disable this behaviour before its clone first activates.
            // Disabling a live official component invokes its save-writing OnDisable.
            need(!r.unbox<bool>(r.call(c,"get_enabled")),"detail: C8 donor must be disabled before activation");
            for(const char *key:{"songDetailCanvas","songNameText","songArtistText","illustratorText","charterText","songCoverImage","levelBarController","levelSliderController","ratingDisplayController","recordInfoBar","unlockInfoBar","difficulty","level","score","acc","chapter8HintControl","songDetailTweenControl"})within(r,root,member(r,c,key));
            inputsOff(r,root);P list=r.get<P>(c,"songs");need(list,"detail: no native songs list");v->originalSongs.set(list);
            v->selected=r.get<int>(c,"selectedSong");v->level=r.get<int>(c,"nowLevel");
            v->privateSongs.set(r.object_new(r.object_get_class(list)));r.call(v->privateSongs.get(),".ctor");r.call(v->privateSongs.get(),"Add",{"SongSelectorItem"},{row});
            v->swapped=true;r.put(c,"songs",v->privateSongs.get());v->shown=true;
            setBool(r,member(r,c,"songDetailCanvas"),"set_enabled",true);bindC8(r,*v,row,slot,coverSprite);
            int state=1;r.call(member(r,c,"songDetailTweenControl"),"SetState",{"System.Int32"},{&state});
            c8Speech(r,root,member(r,c,"chapter8HintControl"),speech);
        }
        v->coverOverride=coverSprite!=nullptr;bindPresentation(r,*v,config,lockedSlots);present(r,*v,0,true);
        uint64_t id=v->id;current=std::move(v);return id;
    }catch(const std::exception &e){warn(e.what());}}@catch(NSException *e){warn(e.reason.UTF8String);}
    cleanup(r,*v);return 0;
}
bool update(Runtime &r,uint64_t token,P row,int slot,P coverSprite,NSDictionary *presentation,unsigned lockedSlots){
    if(!NSThread.isMainThread||!current||current->id!=token||&current->root.r!=&r)return false;
    @try{try{
        Options config=options(presentation);
        validateRow(r,row,slot);Visit &v=*current;P c=v.controller.get();need(r.alive(c)&&r.alive(v.root.get()),"detail: donor unloaded");
        coverSprite=prepareCover(r,v,config.coverPath,config.coverData,coverSprite);restorePresentation(r,v);
        if(v.style==Style::c8)bindC8(r,v,row,slot,coverSprite);
        else if(v.row.get()!=row||(v.coverOverride&&!coverSprite))r.call(c,"Open",{"SongSelectorItem","System.Int32","System.Boolean"},{row,&slot,&v.narrow});
        else r.call(c,"UpdateInfo",{"SongSelectorItem","System.Int32"},{row,&slot});
        if(v.style==Style::c9)exactC9Cover(r,c,row,coverSprite);
        v.coverOverride=coverSprite!=nullptr;v.row.set(row);bindPresentation(r,v,config,lockedSlots);
        present(r,v,v.clock.started?v.clock.last-v.clock.epoch:0,true);return true;
    }catch(const std::exception &e){warn(e.what());}}@catch(NSException *e){warn(e.reason.UTF8String);}
    close(r,token);return false;
}
bool tick(Runtime &r,uint64_t token){
    double seconds=std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    return tick(r,token,seconds);
}
bool tick(Runtime &r,uint64_t token,double elapsedSeconds){
    if(!NSThread.isMainThread||!current||current->id!=token||&current->root.r!=&r)return false;
    double elapsed=0;if(!current->clock.advance(elapsedSeconds,elapsed))return false;
    @try{try{
        need(r.alive(current->root.get())&&r.alive(current->controller.get()),"detail: donor unloaded");
        present(r,*current,elapsed);return true;
    }catch(const std::exception &e){warn(e.what());}}@catch(NSException *e){warn(e.reason.UTF8String);}
    close(r,token);return false;
}
void close(Runtime &r,uint64_t token){
    if(!NSThread.isMainThread||!current||current->id!=token||&current->root.r!=&r)return;
    auto v=std::move(current);cleanup(r,*v);
}
}
