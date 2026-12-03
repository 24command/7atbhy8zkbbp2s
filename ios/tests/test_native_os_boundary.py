"""Exercise the native OS boundary with a fake Unity runtime and scene clock."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from test_native_os_transition_support import compile_cpp, run_cpp

SRC = Path(__file__).resolve().parents[1] / 'PhiMod/Sources'
COORD = (SRC / 'PMNativeOSCoordinator.mm').read_text(encoding='utf-8-sig')
CUT = (SRC / 'PMNativeOSManualTransition.inc').read_text(encoding='utf-8-sig')
HOOK = (SRC / 'PMHookBackend.mm').read_text(encoding='utf-8-sig')


def definition(text, signature):
    start = text.index(signature)
    depth = 0
    for pos in range(text.index('{', start), len(text)):
        depth += (text[pos] == '{') - (text[pos] == '}')
        if not depth:
            return text[start:pos + 1]
    raise AssertionError(signature)


class BoundaryTests(unittest.TestCase):
    def test_hook_precedence(self):
        for name, call in [('onPointerClick', 'pointerClick(R(),self,event)'),
                           ('onSubmit', 'press(R(),self)'), ('onPress', 'press(R(),self)')]:
            body = definition(HOOK, 'void ' + name + '(').split('{', 1)[1].lstrip()
            self.assertTrue(body.startswith('if(pmnativecoordinator::' + call + ')return;'))
            if name == 'onPress':
                self.assertEqual(body.count('pmnativecoordinator::'), 2)
                self.assertLess(body.index('dispatchModButton(self)'), body.index('chapterPlay(R(),self,stock)'))
                self.assertIn('if(!pmnativecoordinator::chapterPlay(R(),self,stock))stock();', body)
            elif name == 'onPointerClick':
                self.assertEqual(body.count('pmnativecoordinator::'), 2)
                self.assertLess(body.index('blockChallengeButton'),body.index('chapterPointer('))
                self.assertLess(body.index('chapterPointer('),body.index('h::buttonClick'))
            else:
                self.assertEqual(body.count('pmnativecoordinator::'), 2)
                self.assertLess(body.index('dispatchModButton(self)'),body.index('chapterPlay('))
        unload = definition(HOOK, 'void onOSSceneUnloaded(')
        self.assertLess(unload.index('os::sceneUnloaded'), unload.index('pmnativecoordinator::sceneUnloaded'))
        self.assertLess(unload.index('if (!owned)'), unload.index('orig<'))

    def test_return_claim_and_graph_cleanup(self):
        ready = definition(COORD, 'void ready(')
        for check in ('[chapter isEqual:key]', 'revision==PMContentStore.shared.revision',
                      'handoffScene==ownerScene', 'epoch==generation', 'selector==owner'):
            self.assertIn(check, ready)
        self.assertNotIn('startSelection(', ready)
        play = definition(COORD, 'bool playSelection(Runtime &r,NSDictionary *card,NSDictionary *choice){')
        self.assertIn('scene::play(', play)
        self.assertIn('rows::resolveStart(gameRuntime,sid,diff,challengeAccess)', play)
        self.assertNotIn('leaveToSongSelector', play)
        self.assertIn('playSelection(r,detail,selected)', definition(COORD,'void dispatchOwned('))
        clear = definition(COORD, 'void clearScene(')
        for operation in ('stopClock()', '[actions invalidate]', 'panel::close(', 'map::close(',
                          'chrome::close(', 'rows::release()'):
            self.assertIn(operation, clear)

    def test_preview_bypasses_persistent_unlock_intro(self):
        play = definition(COORD, 'bool playSelection(Runtime &r,NSDictionary *card,NSDictionary *choice){')
        gate='if([card[@"preview"] boolValue]){resume(YES);return started;}'
        self.assertIn(gate,play)
        self.assertLess(play.index(gate),play.index('pmunlock::chapterStartIntro'))
        self.assertIn('else started=scene::play',play)

    def test_back_can_cancel_an_uncommitted_entrance(self):
        busy = definition(COORD, 'void dispatchOwned(').split('if(busy){', 1)[1].split('if(mode==Mode::map && map::press', 1)[0]
        self.assertIn('chrome::press(r,b).intent==chrome::Intent::Back', busy)
        self.assertIn('scene::cancelPreparingPlay(r,visit)', busy)
        self.assertIn('if(mode==Mode::detail)closePanel(r)', busy)
        self.assertIn('else if(mode==Mode::map)leave(r,true)', busy)
        scene = (SRC/'PMNativeOSScene.mm').read_text('utf8')
        cancel = definition(scene, 'bool cancelPreparingPlay(')
        self.assertIn('play->visit!=visit || play->committed', cancel)
        self.assertIn('entrance::finish(play,false)', cancel)

    def test_default_entry_before_first_render(self):
        hook = definition(HOOK, 'void onOSSceneLoaded(')
        self.assertIn('mode==0 && !pmnativecoordinator::transitioning()', hook)
        self.assertIn('if(os::isSongSelector(R(),scene.handle))', hook)
        preload = definition(COORD, 'void selectorLoaded(')
        self.assertNotIn('initWithChapter:', preload)
        self.assertLess(preload.index('coverSelector('), preload.index('loadChapter:key completion:'))
        self.assertIn('handle==handoffScene', preload)
        self.assertIn('bridge.ticket==ticket && bridge.cover', preload)
        ready = definition(COORD, 'void ready(')
        self.assertNotIn('"Back"', ready)
        leave = definition(COORD, 'bool leave(')
        self.assertIn('back ? scene::leaveToChapter(r,returned) : scene::leaveToSongSelector(r,returned)', leave)
        self.assertLess(leave.index('return false;', leave.index('scene::leaveToChapter')), leave.index('clearScene(r)'))

    def test_live_selector_guards_release_speculative_cover(self):
        content = (SRC / 'PMContentRuntime.mm').read_text('utf-8-sig')
        begin = definition(content, 'static void beginChapterOS(')
        self.assertIn('abortSelectorEntry(r)', begin.split('if(![key hasPrefix:', 1)[1].split('return;', 1)[0])
        self.assertIn('else {pmnativecoordinator::ordinaryChapter(key);setGameplayPresentations(nil);pmnativecoordinator::abortSelectorEntry(r);}', begin.split('hasChapterScript:', 1)[1])

    def test_dispatch_and_scene_lifetime(self):
        # Compile the production entry points with simulated Unity calls. No Apple SDK required.
        cxx = os.getenv('CXX') or shutil.which('clang++') or shutil.which('g++')
        if not cxx:
            self.skipTest('requires C++17 compiler')
        command = [cxx] + (['c++'] if Path(cxx).stem == 'zig' else [])
        code = r'''
#include <cassert>
#include <cstdint>
#include <initializer_list>
#include <functional>
#include <stdexcept>
using P=void*;
#define nil nullptr
struct Runtime {
    int activeScene=17, queries=0, mouse=0;
    bool loadOver=false,lockTouch=false,exit=false,moving=false;
    bool alive(P p){return p!=nullptr;}
    P gchandle_get_target(uint32_t handle){return handle ? this : nullptr;}
    void gchandle_free(uint32_t) {++freed;}
    int freed=0;
    P klass(const char*) {return this;}
    template<class T>T staticValue(P,const char *name,const char*){return name[1]=='o' && name[2]=='a' ? loadOver : lockTouch;}
    template<class T>T get(P,const char *name){return name[0]=='e' ? exit : moving;}
    P type(const char*,const char*) {return this;}
    P stat(P,const char*) {return &activeScene;}
    P call(P,const char*) {++queries; if(mouse<0)throw std::runtime_error("event expired");return &mouse;}
    int enumValue(P v,const char*) {return *static_cast<int*>(v);}
} runtime, other;
bool waiting=false;bool menuBlocksInput(Runtime &r){return waiting && &r==&runtime;}
int sceneHandle(Runtime&,P value){return *static_cast<int*>(value);}
void PMDiagnosticsWrite(const char*){}
void PMDoorDiscardPreviewOutcome(){}
void stopMenuMedia(){}
Runtime *game=&runtime;
int handoffScene=0, actions=0, closes=0, releases=0, ownedButton, retailButton;
P selector=nullptr, program=nullptr, chapter=nullptr;
uint64_t generation=3,visit=0,requestedEntry=0;
uint64_t cutTicket=0;
bool listStaging=false;
void cancelRouteCut(){cutTicket=0;}
namespace transition {void rememberReveal(Runtime&){} }
int entries=0;

int gameplayPlansMarker;
namespace pmcontent {P plans=nullptr;void setGameplayPresentations(P value){plans=value;}}
struct PMNativeOSProgram {bool listFirst=false,listSwitchHidden=false;int selectedLifeTier=0;P bySong=&gameplayPlansMarker;} lua;
using NSString=int;
struct NSError {struct {const char *UTF8String;} localizedDescription;};
using PMNativeOSLoadCompletion=std::function<void(PMNativeOSProgram*,NSError*)>;
struct { uint32_t cover=0; int handle=0; Runtime *runtime=nullptr;
    NSString *chapter=nullptr; int revision=0; PMNativeOSProgram *program=nullptr;
    bool loading=false,menuAuthored=false;PMNativeOSLoadCompletion waiter;uint64_t ticket=0; } bridge;
PMNativeOSProgram *takeMenuPlan(Runtime&,int,NSString*,bool &authored){authored=false;return nullptr;}
int loads=0,binds=0,lifeTier=0;
bool visible=false,checkpoint=false;
bool PMChapterOSHasRoutedCheckpoint(NSString*) {return checkpoint;}
PMNativeOSLoadCompletion worker;
void loadChapter(NSString*,PMNativeOSLoadCompletion cb){assert(!worker);++loads;worker=cb;}
void finishWorker(PMNativeOSProgram *p){auto done=worker;worker=nil;done(p,nil);}
void coverSelector(Runtime&,int){bridge.cover=1;}
std::function<void()> timeout;
#define dispatch_after(delay,queue,action) timeout=action
void releaseEntryCover(Runtime&){bridge.cover=0;}
void resetEntryBridge(Runtime&r){releaseEntryCover(r);auto ticket=bridge.ticket+1;bridge={};bridge.ticket=ticket;}

namespace toggle {
    enum class Face {Hidden,List};
    bool bind(Runtime&,P,const char*) {++binds;return true;}
    void show(Runtime&,Face face,bool enabled){visible=enabled && face==Face::List;}
    bool owns(Runtime&,P b){return b==&ownedButton;}
    void release(Runtime&){++releases;}
}
void sceneUnloaded(Runtime&,int,bool);
void clearScene(Runtime& r,uint64_t closingVisit){
    assert(visit==0 && closingVisit==33);++closes;
    sceneUnloaded(r,9,true);  // synchronous callback during cleanup
}
template<class F>void guardInput(F f){try{f();}catch(const std::exception&){}}
'''
        code += definition(COORD, 'enum class Mode') + '; Mode mode=Mode::idle;\n'
        code += r'''
bool refuse=false, gated=false,busy=false;
int loadMessages=0;void PMOSShowLoadError(const char*){++loadMessages;}
int revision=1, leaves=0, restores=0, destroys=0;
struct {struct {int revision=1;} shared;} PMContentStore;
double now=0;
double cutTime(Runtime&) {return now;}
int activeCutScene(Runtime&r){return r.activeScene;}
void enter(Runtime&){++entries;if(mode==Mode::listCut && !refuse)mode=Mode::entering;}
void beginChapterCut(Runtime&r){enter(r);}
namespace scene { P activeRoot(Runtime &r){return &r;} }
bool leave(Runtime&,bool){++leaves;if(refuse)return false;mode=Mode::returning;return true;}
bool presentMap(Runtime&){++restores;mode=Mode::map;return true;}
void destroyCut(Runtime&,P){++destroys;}
template<class F>bool cutChecked(F f){try{f();return true;}catch(...){return false;}}
'''
        code = '#include \"' + (SRC / 'PMNativeOSNavigation.hpp').as_posix() + '\"\n' + code
        code += 'pmnativeosnavigation::Visit navigation;\n'
        code += 'void dispatchOwned(Runtime&,P){++actions;mode=Mode::idle;}\n'
        for method in ('bool selectorReady(', 'void normalStart(', 'void abortSelectorEntry(', 'void selectorFrame(', 'void discardHandoff(', 'void returned(', 'bool transitioning(', 'void detach(',
                       'void sceneUnloaded(', 'bool claims(', 'bool dispatch(', 'bool press(', 'bool pointerClick('):
            code += definition(COORD, method).replace('chapter.UTF8String?:""', '(chapter ? "pm_test" : "")') + '\n'
        # Keep ready()'s branches and callback intact. Translate only ObjC syntax
        # for the portable fake runtime, whose chapter keys are interned pointers.
        callbacks = '\n'.join(definition(COORD, signature) for signature in (
            'bool wantsOSHome(', 'void selectorPreloaded(', 'void selectorLoaded(', 'void ready('))
        # Foundation persistence runs separately in PMChapterFacePreferenceTest (fresh processes).
        callbacks = callbacks.replace('pmchapterface::read(NSUserDefaults.standardUserDefaults,key)', 'pmnativeosnavigation::Face::Default')
        callbacks = callbacks.replace('NSString *reason=err.localizedDescription ?: @"章节脚本加载失败";',
            'const char *reason=err ? err->localizedDescription.UTF8String : "load failed";')
        callbacks = callbacks.replace('PMOSShowLoadError([reason stringByAppendingString:@"\\n修正文件后可点击 OS 按钮重新加载。"]);',
            'PMOSShowLoadError(reason);').replace('reason.UTF8String','reason')
        for objc, cpp in {
            'key.UTF8String?:""': '"pm_test"',
            '[chapter isEqual:key]': '(chapter==key)', '[bridge.chapter isEqual:key]': '(bridge.chapter==key)',
            '[key copy]': 'key', 'key.UTF8String': '"pm_test"', '^bool{': '[=](){', '^{': '[=](){', '^(':'[=](',
            'p.listSwitchHidden': 'p->listSwitchHidden', 'p.listFirst': 'p->listFirst',
            'p.bySong': 'p->bySong', 'p.selectedLifeTier': 'p->selectedLifeTier', 'err.localizedDescription': 'err->localizedDescription',
            '[PMNativeOSProgram loadChapter:key completion:loaded]': 'loadChapter(key,loaded)',
            '[PMNativeOSProgram loadChapter:key completion:': 'loadChapter(key,', '}];': '});',
        }.items():
            callbacks = callbacks.replace(objc, cpp)
        code += callbacks + '\n'
        code += r'''
int main(){
    Runtime &r=runtime; P button=&ownedButton,event=&runtime;
    waiting=true;assert(press(r,button) && pointerClick(r,button,event) && !actions && !r.queries);
    assert(!press(other,button));waiting=false;
    mode=Mode::list;selector=button;requestedEntry=generation;
    selectorFrame(r,button);assert(!entries && requestedEntry);
    r.lockTouch=true;r.loadOver=true;selectorFrame(r,button);assert(!entries);
    r.lockTouch=false;r.moving=true;selectorFrame(r,button);assert(!entries);
    r.moving=false;selectorFrame(r,event);assert(!entries);
    selectorFrame(r,button);selectorFrame(r,button);assert(entries==1 && !requestedEntry);
    // An unready selector stays covered, even before ready() can claim it.
    mode=Mode::loading;bridge={1,17,&r};assert(claims(r,&retailButton));
    mode=Mode::list;requestedEntry=generation;r.lockTouch=true;selectorFrame(r,button);
    assert(bridge.cover && requestedEntry);r.lockTouch=false;
    selectorFrame(r,button);assert(!bridge.cover && !requestedEntry); // rejected entry
    bridge.cover=1;mode=Mode::entering;abortSelectorEntry(r);assert(bridge.cover);
    sceneUnloaded(r,88,false);assert(bridge.cover);sceneUnloaded(r,17,false);assert(!bridge.cover);
    for(auto passive:{Mode::idle,Mode::loading}){
        mode=passive; assert(!pointerClick(r,button,event));assert(!press(r,button));
    }
    mode=Mode::list;assert(!pointerClick(r,&retailButton,event));assert(r.queries==0);
    for(auto owned:{Mode::list,Mode::entering,Mode::map,Mode::detail,Mode::returning}){
        mode=owned; P b=owned==Mode::list?button:&retailButton;
        int before=actions;
        for(int ignored:{1,2,-1}){r.mouse=ignored;assert(pointerClick(r,b,event));}
        assert(pointerClick(r,b,nullptr));assert(actions==before);
        r.mouse=0; assert(pointerClick(r,b,event));assert(actions==before+1);
        mode=owned;int queries=r.queries;assert(press(r,b));assert(actions==before+2 && r.queries==queries);
    }
    mode=Mode::detail;visit=33;sceneUnloaded(other,9,true);sceneUnloaded(r,9,false);
    assert(visit==33 && closes==0);sceneUnloaded(r,9,true);sceneUnloaded(r,9,true);
    assert(closes==1 && releases==1 && generation==4 && !visit && !claims(r,button));
    mode=Mode::returning;visit=34;
    sceneUnloaded(r,9,true);assert(visit==34 && closes==1 && transitioning());
    returned(r,33,true);assert(visit==34 && transitioning());
    returned(r,34,true);assert(!visit && !claims(r,button) && handoffScene==17);
    detach(r);sceneUnloaded(r,98,false);assert(handoffScene==17);
    sceneUnloaded(r,17,false);assert(!handoffScene);
    mode=Mode::returning;visit=35;returned(r,35,false);
    assert(!claims(r,button) && !handoffScene);
    // The persistent owner claims input across source destruction and modes.
    // Timing, source/revision rejection, restoration, and stale callbacks now
    // execute against Gate/requestCutTarget/finishRouteCut in transition tests.
    selector=button;
    for(auto dir:{Mode::listCut,Mode::mapCut}){
        mode=dir;cutTicket=101;assert(transitioning() && claims(r,&retailButton));
        mode=Mode::idle;assert(claims(r,&retailButton)); // Single unload is not an input gap.
        assert(!claims(other,&retailButton));
        cutTicket=0;assert(!claims(r,&retailButton));
    }
    mode=Mode::listPending;assert(!transitioning() && claims(r,&retailButton));
    // Exercise actual ready() with the C9 archive's home and switch settings.
    mode=Mode::idle;r.mouse=17;NSString key=1;
    selectorLoaded(r,17,&key);assert(bridge.cover && loads==1);
    ready(r,button,&key);assert(!binds && loads==1 && bridge.cover && !pmcontent::plans); // join running preload
    finishWorker(nil);assert(loads==2 && !binds && !bridge.cover); // one live retry
    finishWorker(&lua);assert(visible && binds==1 && requestedEntry==generation && pmcontent::plans==lua.bySong);
    resetEntryBridge(r);selectorLoaded(r,17,&key);finishWorker(&lua); // preload wins
    assert(bridge.cover && bridge.program==&lua);
    timeout();assert(!bridge.cover);
    ready(r,button,&key);assert(loads==3 && binds==2 && requestedEntry==generation);
    handoffScene=17;resetEntryBridge(r);selectorLoaded(r,17,&key);
    assert(!bridge.cover && !worker); // explicit map-to-list return
    ready(r,button,&key);finishWorker(&lua);
    assert(!handoffScene && visible && requestedEntry!=generation);
    selectorLoaded(r,17,&key);ready(r,button,&key);auto oldTimeout=timeout;
    auto stale=worker;worker=nil;sceneUnloaded(r,17,false);detach(r);
    selectorLoaded(r,18,&key);stale(&lua,nil);oldTimeout();
    assert(!bridge.program && bridge.cover && !bridge.waiter && binds==3);
    lua.listFirst=true;finishWorker(&lua);assert(!bridge.cover); // list home
    r.mouse=18;ready(r,button,&key);assert(visible && binds==4 && requestedEntry!=generation);
    resetEntryBridge(r);checkpoint=true;selectorLoaded(r,18,&key);ready(r,button,&key);
    finishWorker(&lua);assert(bridge.cover && requestedEntry==generation);
    resetEntryBridge(r);selectorLoaded(r,18,&key);finishWorker(nil); // failure before ready
    ready(r,button,&key);finishWorker(nil);assert(!worker && !bridge.cover && mode==Mode::list && visible && !program && !requestedEntry && loadMessages==1);
    // A retry explicitly opens OS even though the visible List was remembered.
    navigation.presentedList("pm_test",true,true,true);
    ready(r,button,&key);finishWorker(&lua);assert(program==&lua && requestedEntry==generation);
    resetEntryBridge(r);selectorLoaded(r,18,&key);ready(r,button,&key);detach(r);
    finishWorker(nil);assert(!worker && !bridge.cover && mode==Mode::idle); // obsolete waiter cannot retry
    resetEntryBridge(r);selectorLoaded(r,18,&key);ready(r,button,&key);
    int priorBinds=binds;++PMContentStore.shared.revision;finishWorker(&lua);
    assert(!worker && !bridge.cover && mode==Mode::idle && binds==priorBinds);
    ready(r,button,&key);finishWorker(&lua);assert(visible && binds==priorBinds+1);
    resetEntryBridge(r);selectorLoaded(r,18,&key);finishWorker(&lua);
    r.mouse=-1;ready(r,button,&key); // failed scene lookup invalidates just the speculative entry
    assert(!bridge.cover && worker);finishWorker(&lua);assert(visible && requestedEntry==generation);
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            exe = compile_cpp(code, tmp, 'boundary')
            run_cpp(self, exe)


if __name__ == '__main__':
    unittest.main()
