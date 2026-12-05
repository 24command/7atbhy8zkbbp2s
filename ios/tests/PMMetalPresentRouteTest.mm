#import <Foundation/Foundation.h>
#import "../PhiMod/Sources/PMMetalPresentRoute.h"

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <mach-o/dyld.h>
#import <mach/vm_prot.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#endif
#include <set>
#include <atomic>
#include <cstring>
#include <cassert>
#include <cstdio>
#include <cstdlib>

@interface PMRouteTestBuffer : NSObject
@property(nonatomic, strong) NSObject *commandQueue;
@end

@implementation PMRouteTestBuffer
@end

static PMRouteTestBuffer *bufferOn(NSObject *queue) {
    PMRouteTestBuffer *buffer = [PMRouteTestBuffer new];
    buffer.commandQueue = queue;
    return buffer;
}

static void expectConsume(id buffer, unsigned generation, id expected, const char *reason) {
    if (PMConsumeScheduledPresent(buffer, generation) != expected) {
        std::fprintf(stderr, "PMMetalPresentRouteTest: %s\n", reason);
        std::exit(EXIT_FAILURE);
    }
}

static void testOverlappingFrames() {
    NSObject *queue = [NSObject new];
    PMRouteTestBuffer *first = bufferOn(queue);
    PMRouteTestBuffer *second = bufferOn(queue);
    PMRouteTestBuffer *unscheduled = bufferOn(queue);
    PMRouteTestBuffer *otherQueueBuffer = bufferOn([NSObject new]);
    NSObject *firstDrawable = [NSObject new];
    NSObject *secondDrawable = [NSObject new];
    const unsigned generation = 17;

    PMRememberScheduledPresent(first, firstDrawable, generation);
    PMRememberScheduledPresent(second, secondDrawable, generation);
    expectConsume(unscheduled, generation, nil, "unmarked buffer on the same queue stole a route");
    expectConsume(otherQueueBuffer, generation, nil, "unrelated queue stole a route");

    // Consume in reverse order, with the older frame still pending during the retry.
    expectConsume(second, generation, secondDrawable, "second buffer lost its acquired drawable");
    expectConsume(second, generation, nil, "second buffer delivered a route twice");
    expectConsume(first, generation, firstDrawable, "first buffer lost its acquired drawable");
    expectConsume(first, generation, nil, "first buffer delivered a route twice");
}

static void testGenerationReset() {
    PMRouteTestBuffer *buffer = bufferOn([NSObject new]);
    NSObject *oldDrawable = [NSObject new];
    NSObject *newDrawable = [NSObject new];
    const unsigned beforeReset = 17, afterReset = 18;

    PMRememberScheduledPresent(buffer, oldDrawable, beforeReset);
    expectConsume(buffer, afterReset, nil, "pending drawable crossed the generation reset");
    PMRememberScheduledPresent(buffer, newDrawable, afterReset);
    expectConsume(buffer, afterReset, newDrawable, "fresh handoff failed on the reused buffer");
    expectConsume(buffer, afterReset, nil, "fresh handoff was not consumed");
}

@interface PMMockDrawable : NSObject
@property (nonatomic) bool presented;
- (id)texture;
- (id)layer;
@end
@implementation PMMockDrawable
- (id)texture{return self;}
- (id)layer{return self;}
- (void)present{self.presented=true;}
@end
@interface PMMockCommand : NSObject
@property(nonatomic,copy) void (^scheduled)(id);
@property(nonatomic) bool committed;
@end
@implementation PMMockCommand
- (void)addScheduledHandler:(void (^)(id))handler{self.scheduled=handler;}
- (void)commit{self.committed=true;if(self.scheduled)self.scheduled(self);}
@end
// Two sibling buffer implementations; the probes do not have to be the exact
// class Unity allocates. Inherited methods must not be swizzled twice.
@interface PMOtherCommand : PMMockCommand @end
@implementation PMOtherCommand @end
namespace {
std::atomic<unsigned> generation{1}; int applies=0; static __weak id wantDrawable;
void report(NSString *){}
static id<MTLBuffer> pixelProbe;
void safeRender(id cb,id drawable,unsigned g){
    assert(![(PMMockDrawable*)drawable presented]);assert(drawable==wantDrawable && g==generation);
    if(pixelProbe){
        auto buffer=(id<MTLCommandBuffer>)cb;assert(buffer.status<=MTLCommandBufferStatusEnqueued);
        auto enc=[buffer blitCommandEncoder];assert(enc);
        [enc fillBuffer:pixelProbe range:NSMakeRange(0,4) value:0x35];[enc endEncoding];
    }else assert(![(PMMockCommand*)cb committed]);
    ++applies;
}
#include "../PhiMod/Sources/PMMetalScheduledPresent.inc"
void runIntegration(){
    PMMockDrawable *d=[PMMockDrawable new];wantDrawable=d;
    void (^handler)(id)=^(id){[d present];};
    const void *invoke=nullptr;memcpy(&invoke,(const uint8_t*)(__bridge const void*)handler+16,sizeof(invoke));
#if __has_feature(ptrauth_calls)
    invoke=ptrauth_strip(invoke,ptrauth_key_function_pointer);
#endif
    mainPresentInvoke=uintptr_t(invoke);observeScheduled=true;
    bindScheduledMethods(PMMockCommand.class);bindScheduledMethods(PMOtherCommand.class);
    PMOtherCommand *cb=[PMOtherCommand new];[cb addScheduledHandler:handler];assert(applies==0&&!d.presented);
    [cb commit];assert(applies==1&&cb.committed&&d.presented); // original block still ran
    d.presented=false;PMMockCommand *stale=[PMMockCommand new];[stale addScheduledHandler:handler];++generation;
    [stale commit];assert(applies==1&&d.presented);
    PMMockCommand *other=[PMMockCommand new];__block bool ran=false;
    [other addScheduledHandler:^(id){ran=true;}];[other commit];assert(ran&&applies==1);
    // Exercise the same scheduled-block adapter with a real Metal queue. If we
    // encoded in the already-scheduled callback instead, this would fail.
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();if(!device){puts("SKIP Metal GPU part: no device");return;}
    auto q=[device newCommandQueue];auto real=[q commandBuffer];pixelProbe=[device newBufferWithLength:4 options:MTLResourceStorageModeShared];
    assert(q&&real&&pixelProbe);bindScheduledMethods(object_getClass(real));
    auto original=[real blitCommandEncoder];[original fillBuffer:pixelProbe range:NSMakeRange(0,4) value:0x19];[original endEncoding];
    d.presented=false;[real addScheduledHandler:handler];assert(applies==1&&!d.presented);
    [real commit];[real waitUntilCompleted];assert(!real.error && applies==2 && d.presented);
    assert(((uint8_t*)pixelProbe.contents)[0]==0x35);pixelProbe=nil;
    puts("PASS scheduled main-display handoff on Metal: final buffer modified before commit, original presentation preserved");
}
}
int main() {
    @autoreleasepool {
        runIntegration();
        testOverlappingFrames();
        testGenerationReset();
    }
    return 0;
}
