#include "../PhiMod/Sources/PMNativeOSGameplayPresentation.hpp"
#include <array>
#include <cassert>
#include <iostream>
#include <map>
#include <set>
using namespace pmnativegameplay;

// Instrumented load/apply model around the production pure policy. The source
// contracts separately prove that all actual runtime entry points use the gate.
struct NativeHud {
    std::string text="native";
    float alpha=.7f,scale=1.25f,color=.6f;
    int parent=42,layer=5;
    int loads=0,binds=0,eventReads=0,writes=0;
};
struct Attempt {
    Text title,difficulty;
    std::array<NativeHud,7> nodes;
    std::set<int> controlLines;
    std::map<int,int> hudLines;
    int notes=0,shaders=0,independentStoryText=0;
    bool allowed(int code)const{return allowsStoryboardHud(code,title,difficulty);}
    void load(int code,int line){
        controlLines.insert(line); // Never drop a native controller/note lane.
        if(allowed(code)){hudLines[code]=line;++nodes[code-1].loads;}
    }
    void apply(int code){
        if(!allowed(code))return; // Before resources/events AND first mutation.
        auto &n=nodes[code-1];++n.binds;++n.eventReads;++n.writes;
        n.parent=99;n.text="authored HUD";n.alpha=0;n.scale=0;n.color=0;
    }
    void frame(){
        for(auto binding:hudLines)apply(binding.first);
        ++notes;++shaders;++independentStoryText;
    }
};
int main(){
    const Mode modes[]={Mode::normal,Mode::hidden,Mode::scramble,Mode::question};
    int pairs=0;
    for(auto titleMode:modes)for(auto difficultyMode:modes){
        Attempt a;a.title.mode=titleMode;a.difficulty.mode=difficultyMode;
        for(int code=1;code<=7;++code)a.load(code,code-1);
        // Duplicate attachments preserve existing last-line-wins in normal.
        a.load(titleHudCode,20);a.load(difficultyHudCode,21);
        assert(a.controlLines.size()==9);
        for(int code=1;code<=7;++code){
            const bool blocked=(code==6&&titleMode!=Mode::normal)||(code==7&&difficultyMode!=Mode::normal);
            assert(a.allowed(code)==!blocked);
            assert(a.hudLines.count(code)==(blocked?0u:1u));
            if(!blocked&&code>=6)assert(a.hudLines[code]==code+14);
        }
        for(int frame=0;frame<3;++frame){
            a.frame();
            // Direct callers cannot bypass filtering at registration time.
            a.apply(titleHudCode);a.apply(difficultyHudCode);
        }
        for(int code=1;code<=7;++code){
            auto &n=a.nodes[code-1];
            if(!a.allowed(code)){
                // Check BEFORE rendering hidden/question/scramble: not even a
                // transient storyboard value, wrapper or invisible alpha exists.
                assert(n.loads==0&&n.binds==0&&n.eventReads==0&&n.writes==0);
                assert(n.text=="native"&&n.alpha==.7f&&n.scale==1.25f&&n.color==.6f);
                assert(n.parent==42&&n.layer==5);
                auto &policy=code==6?a.title:a.difficulty;
                policy.animation.characters={"X"};policy.animation.length=3;
                assert(policy.render(0));n.text=policy.animation.shown;
                assert(n.text==(policy.mode==Mode::hidden?"":policy.mode==Mode::question?"?":"XXX"));
                assert(n.alpha==.7f&&n.scale==1.25f&&n.color==.6f&&n.parent==42&&n.layer==5);
            }else{
                assert(n.loads>0&&n.binds>0&&n.eventReads>0&&n.writes>0);
                assert(n.text=="authored HUD"&&n.alpha==0&&n.scale==0&&n.parent==99);
            }
        }
        assert(a.notes==3&&a.shaders==3&&a.independentStoryText==3);
        // Policy does not depend on render success, time, cached text or RNG.
        bool before=a.allowed(6);a.title.animation.shown="arbitrary";a.title.animation.started=false;
        assert(a.allowed(6)==before);
        // End -> next chart / Retry starts with no carried ownership or bindings.
        a=Attempt{};assert(a.hudLines.empty()&&a.controlLines.empty());
        for(int code=1;code<=7;++code)assert(a.allowed(code));
        assert(allowsStoryboardHud(0,a.title,a.difficulty)); // unknown != either field
        assert(allowsStoryboardHud(8,a.title,a.difficulty));
        ++pairs;
    }
    std::cout<<"GameplayStoryboardHud: "<<pairs<<" mode pairs, pre-load/pre-apply zero effects, original parent/layer/visibility, normal passthrough, duplicate lines, unrelated HUD/notes/shaders and reset passed\n";
}
