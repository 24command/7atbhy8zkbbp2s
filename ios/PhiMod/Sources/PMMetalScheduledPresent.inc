// Stock 4.0.4 main display: PresentMTL(0x19a18) registers a block on the
// actual Unity command buffer. Its invoke (0x19af8) calls [drawable present].
// A scheduled/completed callback is too late to append GPU commands. Recognize
// this one Unity block at registration and append immediately BEFORE commit.
// Do not execute the handler early or change the time Unity presents the frame.
std::atomic<uintptr_t> mainPresentInvoke{0};
std::atomic<unsigned> scheduledSeen{0},commitSeen{0};
std::atomic<bool> observeScheduled{false};
uintptr_t verifiedPresentInvoke(){
    const unsigned char uuid[16]={0xfb,0xcd,0x9b,0x6e,0xa0,0x28,0x3e,0xe6,0xbc,0xe2,0xca,0x48,0x34,0x92,0x72,0x96};
    const unsigned char uuid405[16]={0xb5,0xaa,0x81,0x5d,0x50,0xbf,0x33,0x59,0xa3,0x84,0xe6,0x2f,0x3e,0x39,0x63,0x0f};
    for(unsigned i=0;i<_dyld_image_count();++i){
        const char *name=_dyld_get_image_name(i);if(!name||!strstr(name,"/UnityFramework.framework/UnityFramework"))continue;
        auto *h=(const mach_header_64*)_dyld_get_image_header(i);if(!h||h->magic!=MH_MAGIC_64||h->cputype!=CPU_TYPE_ARM64)return 0;
        const uint8_t *p=(const uint8_t*)(h+1),*end=p+h->sizeofcmds;bool match=false,executable=false;
        for(unsigned j=0;j<h->ncmds&&size_t(end-p)>=sizeof(load_command);++j){
            auto *lc=(const load_command*)p;if(lc->cmdsize<sizeof(*lc)||lc->cmdsize>size_t(end-p))return 0;
            if(lc->cmd==LC_UUID&&lc->cmdsize>=sizeof(uuid_command))match=!memcmp(((const uuid_command*)p)->uuid,uuid,16)||!memcmp(((const uuid_command*)p)->uuid,uuid405,16);
            if(lc->cmd==LC_SEGMENT_64&&lc->cmdsize>=sizeof(segment_command_64)){
                auto *seg=(const segment_command_64*)p;
                if(!strncmp(seg->segname,"__TEXT",16)&&!seg->fileoff && seg->filesize>=0x19b00 && (seg->initprot&VM_PROT_EXECUTE))executable=true;
            }
            p+=lc->cmdsize;
        }
        if(!match||!executable)return 0;
        const uint8_t *invoke=(const uint8_t*)h+0x19af8;
        static const uint8_t code[]={0x00,0x10,0x40,0xf9,0x81,0x87,0xf0,0x14}; // ldr x0,[x0,#32]; b _objc_msgSend$present
        return !memcmp(invoke,code,sizeof(code))?uintptr_t(invoke):0;
    }
    return 0;
}
// Block ABI prefix is common to every registration. Only after matching the
// exact verified invoke do we examine the known 40-byte capture layout.
static inline id scheduledDrawable(id handler,uintptr_t expected){
    if(!handler||!expected)return nil;
    auto bytes=(const uint8_t*)(__bridge const void*)handler;
    const void *invoke=nullptr;memcpy(&invoke,bytes+16,sizeof(invoke));
#if __has_feature(ptrauth_calls)
    invoke=ptrauth_strip(invoke,ptrauth_key_function_pointer);
#endif
    if(uintptr_t(invoke)!=expected)return nil;
    const uintptr_t *descriptor=nullptr;memcpy(&descriptor,bytes+24,sizeof(descriptor));
    if(!descriptor||descriptor[1]!=40)return nil;
    const void *captured=nullptr;memcpy(&captured,bytes+32,sizeof(captured));return (__bridge id)captured;
}
void captureScheduledPair(id cb,id block){
    unsigned token=generation.load();if(!observeScheduled.load(std::memory_order_acquire))return;
    id drawable=scheduledDrawable(block,mainPresentInvoke.load());if(!drawable)return;
    if(![drawable respondsToSelector:@selector(layer)] || ![drawable respondsToSelector:@selector(texture)])return;
    // The original handler still owns this drawable and will run unchanged.
    PMRememberScheduledPresent(cb,drawable,token);
    if(scheduledSeen.fetch_add(1)==0)report([NSString stringWithFormat:@"Metal main display scheduled: %@",NSStringFromClass(object_getClass(cb))]);
}
void consumeBeforeCommit(id cb){
    if(!observeScheduled.load(std::memory_order_acquire))return;
    unsigned token=generation.load();id drawable=PMConsumeScheduledPresent(cb,token);if(!drawable)return;
    if(commitSeen.fetch_add(1)==0)report(@"Metal main display: applying shaders before Unity commit");
    safeRender(cb,drawable,token);
}
void bindScheduledMethods(Class c){
    static std::set<Method> installed;

    if(!c)return;
    SEL s=@selector(addScheduledHandler:),k=@selector(commit);
    Method a=class_getInstanceMethod(c,s),b=class_getInstanceMethod(c,k);if(!a||!b)return;
    if(installed.insert(b).second){IMP orig=method_getImplementation(b);
        method_setImplementation(b,imp_implementationWithBlock(^(id self){
            @try{consumeBeforeCommit(self);}@catch(NSException *e){(void)e;}
            ((void(*)(id,SEL))orig)(self,k);
        }));}
    if(installed.insert(a).second){IMP orig=method_getImplementation(a);
        method_setImplementation(a,imp_implementationWithBlock(^(id self,id handler){
            @try{captureScheduledPair(self,handler);}@catch(NSException *e){(void)e;}
            ((void(*)(id,SEL,id))orig)(self,s,handler);
        }));}

}
void installScheduledRoute(Class retained,Class unretained){
    auto address=verifiedPresentInvoke();if(!address){report(@"Metal main-display ABI not recognized; direct present only");return;}
    mainPresentInvoke=address;
    // A descriptor-created Unity buffer may be a sibling of our probe, not
    // its subclass. Install once per effective METHOD, including inherited
    // implementations and concrete overrides, without messaging class objects.
    bindScheduledMethods(retained);bindScheduledMethods(unretained);
    unsigned count=0;Class __unsafe_unretained *classes=objc_copyClassList(&count);
    for(unsigned i=0;i<count;++i){Class c=classes[i];
        for(Class parent=c;parent;parent=class_getSuperclass(parent))if(class_conformsToProtocol(parent,@protocol(MTLCommandBuffer))){bindScheduledMethods(c);break;}
    }
    free(classes);
}
