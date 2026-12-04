#pragma once
namespace pmpauseoffset {
// Called while the donor is inactive. Look up the actual components on every
// open; dropping runtime handles does not remove a component from a GameObject.
template<class Object,class Find,class Add,class Enable>
void configureInput(Object current,Find find,Add add,Enable enable) {
    Object event=find(false), module=find(true);
    if (!event && !current) event=add(false);
    bool own=!current || current==event;
    if (!module && own) module=add(true);
    if (module) enable(module,own);
    if (event) enable(event,own);
}
}
