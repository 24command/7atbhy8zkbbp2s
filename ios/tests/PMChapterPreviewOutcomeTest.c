#include "../PhiMod/Core/PMChapterVM.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static PMOSPage page;
static int result,reads,writes;
static int readValue(void *context,const char *key,int *value){
 (void)context;++reads;
 if(!strcmp(key,"test:demo:done"))*value=result!=0;
 else if(!strcmp(key,"test:demo:clear"))*value=result==2;
 else *value=0;
 return 1;
}
static int commit(void *context,const PMOSProgressChange *values,size_t count){
 (void)context;(void)values;(void)count;++writes;return 1;
}
static PMOSSession *start(const char *s){return PMOSStartWithProgress(s,strlen(s),1,&page,(PMOSProgress){0,readValue,commit});}
int main(void){
 for(result=0;result<3;++result){
  char text[2048];snprintf(text,sizeof(text),
   "local function assert(ok) if not ok then frame{open=999} end end;local p=previewOutcome('demo');assert(p.available==%s and p.cleared==%s and p.failed==%s);"
   "local no=previewOutcome('other');assert(not no.available and not no.cleared and not no.failed);"
   "screen('map');frame{onClick=function() local p=previewOutcome('demo');assert(p.available==%s) end}",
   result?"true":"false",result==2?"true":"false",result==1?"true":"false",result?"true":"false");
  PMOSSession *s=start(text);if(!s)fprintf(stderr,"%s\n",page.error);assert(s);PMOSAction action;
  assert(PMOSClick(s,0,&action));PMOSStop(s);assert(reads>0&&!writes);
 }
 const char *bad[]={"previewOutcome()","previewOutcome('')","previewOutcome('a:b')","previewOutcome('a','b')","progress.set('test:demo:clear',1)"};
 for(unsigned i=0;i<sizeof(bad)/sizeof(*bad);++i){PMOSSession *s=start(bad[i]);assert(!s&&page.error[0]&&!writes);}
 puts("Preview outcome: absent/clear/fail snapshots, read-only callbacks, namespace isolation passed");
 return 0;
}
