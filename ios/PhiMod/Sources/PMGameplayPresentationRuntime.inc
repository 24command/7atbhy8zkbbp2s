// Included in pmcontent. Only immutable per-chart display declarations cross
// the selector/gameplay boundary; never retain the Lua VM, card or song record.
namespace {
NSDictionary *gameplayPresentationPlans=nil;
NSUInteger gameplayPresentationRevision=0;
struct GameplayTextSlot {
 pmnativegameplay::Text text;
 std::vector<uint32_t> labels;
 NSString *display=nil;
 bool failed=false;
};
GameplayTextSlot gameplayTextSlots[2];
pmnativedetail::presentation::Clock gameplayPresentationClock;
uint64_t gameplayPresentationAttempt=0;
void releaseGameplayText(Runtime&r,GameplayTextSlot&slot){
 for(uint32_t handle:slot.labels)r.gchandle_free(handle);
 slot.labels.clear();slot.display=nil;
}
void clearGameplayPresentation(Runtime&r){
 for(auto &slot:gameplayTextSlots){releaseGameplayText(r,slot);slot=GameplayTextSlot{};}
 gameplayPresentationClock={};
}
std::vector<std::string> gameplayCharacters(NSString *value){
 std::vector<std::string> result;
 for(NSUInteger i=0;i<value.length;){NSRange range=[value rangeOfComposedCharacterSequenceAtIndex:i];
  result.emplace_back([[value substringWithRange:range] UTF8String]);i=NSMaxRange(range);}
 return result;
}
void beginGameplayPresentation(Runtime&r){
 clearGameplayPresentation(r);++gameplayPresentationAttempt;
 if(!levelID.length || gameplayPresentationRevision!=PMContentStore.shared.revision)return;
 if(PMDoorPendingIgnoresSongEffects(levelID))return; // Leave the chart/stock HUD intact for this launch only.
 NSDictionary *config=gameplayPresentationPlans[levelID];
 NSArray *keys=@[@"title",@"difficulty"];
 for(size_t i=0;i<2;++i){
  NSDictionary *value=config[keys[i]];NSString *mode=value[@"mode"];
  if(!value || [mode isEqual:@"normal"])continue; // Strict bypass, no native text snapshot.
  auto &slot=gameplayTextSlots[i];auto &text=slot.text;
  if([mode isEqual:@"hidden"])text.mode=pmnativegameplay::Mode::hidden;
  else if([mode isEqual:@"question"])text.mode=pmnativegameplay::Mode::question;
  else if([mode isEqual:@"scramble"])text.mode=pmnativegameplay::Mode::scramble;
  else continue; // The VM rejects unknown modes; do not invent a fallback override.
  if(text.mode!=pmnativegameplay::Mode::scramble)continue;
  auto &animation=text.animation;
  animation.interval=value[@"interval"]?[value[@"interval"] doubleValue]:pmnativedetail::presentation::originalInterval;
  animation.original=!value[@"characters"];
  animation.characters=gameplayCharacters(value[@"characters"]?:[NSString stringWithUTF8String:pmnativedetail::presentation::originalCharacters]);
  animation.length=animation.original?pmnativedetail::presentation::originalSourceLength:0;
  animation.random=gameplayPresentationAttempt*2+i;
 }
}
} // namespace

bool allowsGameplayStoryboardHud(int code) noexcept {
 return pmnativegameplay::allowsStoryboardHud(code,gameplayTextSlots[0].text,gameplayTextSlots[1].text);
}

void endGameplayPresentation(Runtime&r) noexcept {
 clearGameplayPresentation(r);
 // The owned-level destroy hook reaches here even if feature cleanup fails.
 // Retire wrappers/clip ancestors too, before a Retry can reuse native nodes.
 try{clearHud(r);}catch(const std::exception&e){log([NSString stringWithFormat:@"Gameplay HUD cleanup: %s",e.what()]);}
}

void setGameplayPresentations(NSDictionary *rows){
 NSMutableDictionary *plans=[NSMutableDictionary dictionary];
 for(NSString *identifier in rows){NSDictionary *row=rows[identifier],*config=row[@"presentation"][@"gameplay"];
  if(config && !row[@"presentationError"])plans[identifier]=config;
 }
 gameplayPresentationPlans=plans.count?[plans copy]:nil;
 gameplayPresentationRevision=PMContentStore.shared.revision;
}

void gameplayPresentationFrame(Runtime&r) noexcept {
 // No GameObject/Text discovery, get_text, restoration, clock or write in normal.
 if(!playing || (!gameplayTextSlots[0].text.ownsText()&&!gameplayTextSlots[1].text.ownsText()))return;
 double elapsed=0;
 if(!gameplayPresentationClock.advance(std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(),elapsed))return;
 // Both HUD labels use the card TITLE byte window, not its artist/charter window.
 const char *fields[]={"songsName","songsLevel"};
 for(size_t i=0;i<2;++i){auto &slot=gameplayTextSlots[i];
  if(!slot.text.ownsText()||slot.failed)continue;
  try{
   // Bind the original LevelUICont nodes, not LevelControl's intro labels.
   // Owned fields never enter storyboard HUD registration/binding/update.
   bool stale=false;for(uint32_t handle:slot.labels)if(!r.alive(target(r,handle)))stale=true;
   if(stale)releaseGameplayText(r,slot);
   if(slot.labels.empty()){
    P level=target(r,hudLevel);if(!r.alive(level))continue;
    P ui=r.get<P>(level,"levelUICont");if(!r.alive(ui))continue;
    P go=r.get<P>(ui,fields[i]);if(!r.alive(go))continue;
    P labels=r.children(go,r.type("UnityEngine.UI","Text"));
    if(!labels||!r.array_length(labels))continue;
    if(r.array_length(labels)>64)throw std::runtime_error("gameplay presentation: too many HUD labels");
    for(uintptr_t j=0;j<r.array_length(labels);++j){P label=r.arrayAt(labels,int(j));
     if(!r.alive(label))continue;
     uint32_t handle=r.gchandle_new(label,false);
     if(!handle)throw std::runtime_error("gameplay presentation: HUD label handle allocation failed");
     try{slot.labels.push_back(handle);}catch(...){r.gchandle_free(handle);throw;}
    }
    if(slot.labels.empty())continue;
    auto &animation=slot.text.animation;
    if(slot.text.mode==pmnativegameplay::Mode::scramble&&!animation.original&&!animation.length)
     animation.length=std::max<size_t>(1,gameplayCharacters(r.string(r.call(target(r,slot.labels.front()),"get_text"))).size());
    // A replacement HUD must receive a value even inside the redraw interval.
    if(!slot.display && animation.started){
     NSString *value=[NSString stringWithUTF8String:animation.shown.c_str()];
     slot.display=animation.original?PMOSMojibake(value,pmnativedetail::presentation::originalByteCounts[0]):value;
    }
   }
   auto &animation=slot.text.animation;
   if(slot.text.render(elapsed)){
    NSString *value=[NSString stringWithUTF8String:animation.shown.c_str()];
    slot.display=(slot.text.mode==pmnativegameplay::Mode::scramble&&animation.original)?
     PMOSMojibake(value,pmnativedetail::presentation::originalByteCounts[0]):value;
   }
   if(!slot.display)continue;
   // Render the configured mode on the native node (also between redraws).
   // Storyboard exclusion happens before HUD loading/applying, NOT here.
   // Do not mutate geometry/materials or disable unrelated visual effects.
   for(uint32_t handle:slot.labels){P label=target(r,handle);
    if(r.alive(label)&&![r.string(r.call(label,"get_text")) isEqual:slot.display])
     r.call(label,"set_text",{"System.String"},{r.managedString(slot.display)});
   }
  }catch(const std::exception&e){releaseGameplayText(r,slot);slot.failed=true;
   log([NSString stringWithFormat:@"Gameplay presentation %s: %s",fields[i],e.what()]);}
 }
}
