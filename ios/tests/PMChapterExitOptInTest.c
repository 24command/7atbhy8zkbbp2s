#include "../PhiMod/Core/PMChapterVM.h"
#include <assert.h>
#include <string.h>
static PMOSPage page;
static int build(const char *s) { return PMBuildOSPage(s,strlen(s),3,&page); }
#define CUT "entryTransition{kind='timeline',sequence='fade.pma',duration=2,load='covered',at=.75"
int main(void) {
    assert(build(CUT ",exitToChapter=true}"));
    assert(page.entryTransition.exitToChapter && page.entryTransition.at == .75);
    assert(build(CUT "}") && !page.entryTransition.exitToChapter);
    assert(build(CUT ",exitToChapter=false}") && !page.entryTransition.exitToChapter);
    assert(build("home('os')") && !page.entryTransition.exitToChapter);
    assert(!build(CUT ",exitToChapter=1}") && strstr(page.error,"boolean"));
    assert(!build("entryTransition{kind='native',exitToChapter=true}") && strstr(page.error,"PMA"));
    return 0;
}
