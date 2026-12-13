#import <UIKit/UIKit.h>
#include "PMPauseOffset.hpp"
#include "PMPauseOffsetEdit.hpp"
#include "PMPauseOffsetInput.hpp"
#include "PMChartOffsetRuntime.hpp"
#import "PMSettings.h"
#import "PMDiagnostics.h"
#include <array>

namespace pmpauseoffset {
namespace {
enum Slot { Host, Pause, Root, Slider, Text, Minus, Plus, Count };
struct Row {
    Runtime *r=nullptr;
    P progress=nullptr;
    Allowed allowed=nullptr;
    std::array<uint32_t,Count> handles{};
    NSString *key=nil;
    id resign=nil;
    Edit edit{0};
    P minus=nullptr, plus=nullptr; // identity-only fast path for unrelated button hooks
    bool open=false, disabled=false;
    // Add an input system ONLY to this inactive donor, never to PauseCanvas or the game.
    P get(Slot s) { return handles[s] ? r->gchandle_get_target(handles[s]) : nullptr; }
    void keep(Slot s,P p) {
        if (!r->alive(p) || !(handles[s]=r->gchandle_new(p,false))) throw std::runtime_error("Pause offset donor component missing");
    }
} row;
NSMutableDictionary<NSString*,NSNumber*> *retry;
void retryWrites() {
    for (NSString *key in retry.allKeys) if (pmchartoffset::store(key,retry[key].integerValue)) [retry removeObjectForKey:key];
}
double now() { return NSProcessInfo.processInfo.systemUptime; }
void active(P go,bool yes) { row.r->call(go,"SetActive",{"System.Boolean"},{&yes}); }
bool hierarchy(P go) { return row.r->unbox<bool>(row.r->call(go,"get_activeInHierarchy")); }
void require(bool ok,const char *s) { if (!ok) throw std::runtime_error(s); }
void render(bool setSlider) {
    auto &r=*row.r; float v=float(row.edit.value);
    if (setSlider) r.call(row.get(Slider),"SetValueWithoutNotify",{"System.Single"},{&v});
    auto text=[NSString stringWithFormat:row.edit.value>0?@"+%dms":@"%dms",row.edit.value];
    r.call(row.get(Text),"set_text",{"System.String"},{r.managedString(text)});
}
void sample(bool paint,bool preview=true) {
    auto &r=*row.r;
    // Slider.get_value is a managed-field getter. Its handle also survives
    // SetActive(false) and host teardown, so don't lose the last drag sample.
    float value=r.unbox<float>(r.call(row.get(Slider),"get_value"));
    if (row.edit.sample(value,now())) {
        if (preview) pmchartoffset::preview(row.progress,row.key,row.edit.value);
        if (paint) render(false);
    }
}
void flush(bool exiting) {
    row.edit.flush(now(),exiting,[](int ms){
        if (pmchartoffset::store(row.key,ms)) { [retry removeObjectForKey:row.key]; return true; }
        if (!retry) retry=[NSMutableDictionary new];
        retry[row.key]=@(ms); PMDiagnosticsWrite("Pause offset save failed; retained for retry"); return false;
    });
}
void checkpoint(bool preview=true) {
    if (!row.open) return;
    try { sample(false,preview); } catch(const std::exception &e) { PMDiagnosticsWrite(e.what()); }
    flush(true);
}
void hide(bool preview=true) {
    if (!row.open) return;
    checkpoint(preview); row.open=false;
    P go=row.get(Root); if (row.r->alive(go)) active(go,false);
}
bool eligible() {
    P pc=row.progress; if (!pmchartoffset::bound(pc)) return false;
    auto &r=*row.r;
    if (r.get<bool>(pc,"isPlaying") || !hierarchy(row.get(Host)) || r.get<bool>(row.get(Pause),"onBack") || !row.allowed(pc)) return false;
    P info=r.get<P>(pc,"levelInformation");
    return info && PMSettingBool("showPauseOffset") && r.get<bool>(info,"canPause") && !r.get<bool>(info,"levelOver") && !r.get<bool>(pc,"levelBreak");
}
void coldInput() {
    auto &r=*row.r; P klass=r.type("UnityEngine.EventSystems","EventSystem");
    P root=row.get(Root), module=r.type("UnityEngine.EventSystems","StandaloneInputModule");
    P current=r.stat(klass,"get_current");
    configureInput(r.alive(current)?current:nullptr,
        [&](bool input)->P {
            P local=r.component(root,input?module:klass); return r.alive(local)?local:nullptr;
        },
        [&](bool input)->P {
            P type=r.type_get_object(r.class_get_type(input?module:klass));
            P local=r.call(root,"AddComponent",{"System.Type"},{type});
            require(r.alive(local),"Pause offset local input component missing"); return local;
        },
        [&](P local,bool enabled){ r.call(local,"set_enabled",{"System.Boolean"},{&enabled}); });
}
void fail(const std::exception &e) {
    PMDiagnosticsWrite(e.what()); row.disabled=true;
    try { hide(); } catch(const std::exception &nested) { PMDiagnosticsWrite(nested.what()); }
}
}
void clear() {
    try { hide(false); } catch(const std::exception &e) { PMDiagnosticsWrite(e.what()); }
    if (row.resign) [NSNotificationCenter.defaultCenter removeObserver:row.resign];
    for (uint32_t h:row.handles) if(h) row.r->gchandle_free(h);
    row=Row{};
    retryWrites();
}
void bind(Runtime &r,P pc,Allowed allowed) {
    if (row.progress==pc && row.key && [row.key isEqualToString:PMChartOffsetActiveKey(pc)]) return;
    clear(); NSString *key=PMChartOffsetActiveKey(pc); if (!key) return;
    row.r=&r; row.progress=pc; row.key=key; row.allowed=allowed;
    try {
        P host=r.get<P>(pc,"pauseBar"), pause=r.component(host,r.klass("Pause"));
        require(r.alive(pause)&&r.get<P>(pause,"progressControl")==pc,"Pause offset owner mismatch");
        auto find=[&](P tr,const char *path){return r.call(tr,"Find",{"System.String"},{r.string_new(path)});};
        P tr=find(r.call(host,"get_transform"),"PhiModChartOffset");
        require(r.alive(tr),"Pause offset donor not packaged");
        P go=r.call(tr,"get_gameObject");
        if (r.unbox<bool>(r.call(go,"get_activeSelf"))) {
            active(go,false); throw std::runtime_error("Pause offset donor was not cold");
        }
        row.keep(Host,host); row.keep(Pause,pause); row.keep(Root,go);
        auto part=[&](Slot slot,const char *path,const char *component){
            P child=find(tr,path); require(r.alive(child),"Pause offset child missing");
            row.keep(slot,r.component(child,r.type("UnityEngine.UI",component)));
        };
        part(Slider,"OffsetSetting/OffsetSettingSlider","Slider"); part(Text,"OffsetText","Text");
        part(Minus,"OffsetSetting/SubButton","Button"); part(Plus,"OffsetSetting/AddButton","Button");
        for (Slot slot:{Slider,Minus,Plus}) {
            P event=r.call(row.get(slot),slot==Slider?"get_onValueChanged":"get_onClick");
            P calls=r.get<P>(r.get<P>(event,"m_PersistentCalls"),"m_Calls");
            require(calls && !r.count(calls),"Pause offset rejects donor with persistent listeners");
        }
        // 30.23/30.24 ship the inactive pause clone with the stock -80/+120 range.
        // Only configure this listener-free clone, before restoring the chart value.
        P slider=row.get(Slider);
        float minMS=PMChartOffsetMinMS, maxMS=PMChartOffsetMaxMS;
        bool whole=true;
        r.call(slider,"set_minValue",{"System.Single"},{&minMS});
        r.call(slider,"set_maxValue",{"System.Single"},{&maxMS});
        r.call(slider,"set_wholeNumbers",{"System.Boolean"},{&whole});
        require(r.unbox<bool>(r.call(slider,"get_wholeNumbers")) &&
                r.unbox<float>(r.call(slider,"get_minValue"))==PMChartOffsetMinMS &&
                r.unbox<float>(r.call(slider,"get_maxValue"))==PMChartOffsetMaxMS,"Pause offset slider range mismatch");
        row.minus=row.get(Minus); row.plus=row.get(Plus);
        row.resign=[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *){ checkpoint(); }];
    } catch(const std::exception &e) { fail(e); }
}
void tick(P pc) {
    if (pc!=row.progress || row.disabled || !row.key) return;
    try {
        if (!eligible()) { hide(); return; }
        if (!row.open) {
            retryWrites(); NSNumber *unsaved=retry[row.key];
            row.edit=Edit((int)(unsaved?unsaved.integerValue:PMChartOffsetMilliseconds(row.key)));
            coldInput(); render(true); row.open=true; active(row.get(Root),true);
        } else { sample(true); flush(false); }
    } catch(const std::exception &e) { fail(e); }
}
void close(P pc) { if(pc==row.progress) try{ hide(); }catch(const std::exception &e){fail(e);} }
bool press(P button,P event) {
    if (!button || (button!=row.minus && button!=row.plus)) return false;
    try {
        auto &r=*row.r;
        if (!row.open || !eligible() || !r.unbox<bool>(r.call(button,"IsInteractable"))) return true;
        if(event && r.enumValue(r.call(event,"get_button"),"UnityEngine.EventSystems.PointerEventData.InputButton")!=0) return true;
        sample(true); // honor a drag delivered since the last Update
        if (row.edit.sample(float(row.edit.value+(button==row.plus?1:-1)),now())) {
            render(true); pmchartoffset::preview(row.progress,row.key,row.edit.value); flush(true);
        }
    } catch(const std::exception &e) { fail(e); }
    return true; // 4.0.4 inlines Button.Press in OnPointerClick and OnSubmit
}
}
