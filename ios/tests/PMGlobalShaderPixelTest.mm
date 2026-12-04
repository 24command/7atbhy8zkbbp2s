#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cassert>
#include <cstdio>
#include <cstring>
// Exercise the actual MSL emitted for the global-material fixture. Render on a
// private attachment, feed its output to the same pipeline with new uniforms,
// then read pixels back. No CAMetalLayer, Unity, or in-game timing is simulated.
int main(int argc,char**argv){ @autoreleasepool {
    assert(argc==2); id<MTLDevice> d=MTLCreateSystemDefaultDevice();
    if(!d){puts("SKIP pixel readback: host has no Metal device");return 0;}
    NSError *error=nil; NSString *src=[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&error];assert(src);
    auto lib=[d newLibraryWithSource:src options:nil error:&error];if(!lib)NSLog(@"%@",error);assert(lib);
    MTLRenderPipelineDescriptor *desc=[MTLRenderPipelineDescriptor new];
    desc.vertexFunction=[lib newFunctionWithName:@"pmVertex"];desc.fragmentFunction=[lib newFunctionWithName:@"pmFullFragment"];desc.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
    auto pipeline=[d newRenderPipelineStateWithDescriptor:desc error:&error];assert(pipeline);
    auto sampler=[d newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]];
    auto tex=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2 height:1 mipmapped:NO];tex.usage=MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget;tex.storageMode=MTLStorageModePrivate;
    auto input=[d newTextureWithDescriptor:tex],a=[d newTextureWithDescriptor:tex],b=[d newTextureWithDescriptor:tex];
    auto bytes=[d newBufferWithLength:768 options:MTLResourceStorageModeShared];assert(bytes&&input&&a&&b&&sampler);
    unsigned char start[]={0,0,0,255,255,255,255,255};memcpy(bytes.contents,start,8);
    auto queue=[d newCommandQueue];auto cb=[queue commandBufferWithUnretainedReferences];auto copy=[cb blitCommandEncoder];auto zero=MTLOriginMake(0,0,0);auto sz=MTLSizeMake(2,1,1);
    [copy copyFromBuffer:bytes sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:256 sourceSize:sz toTexture:input destinationSlice:0 destinationLevel:0 destinationOrigin:zero];[copy endEncoding];
    // Explicit references keep resources alive for this unretained test command buffer.
    NSArray *pins=@[bytes,input,a,b,sampler,pipeline];[cb addCompletedHandler:^(id<MTLCommandBuffer>){(void)pins;}];
    for(int stage=0;stage<2;++stage){
        auto pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=stage?b:a;
        pass.colorAttachments[0].loadAction=MTLLoadActionDontCare;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        auto enc=[cb renderCommandEncoderWithDescriptor:pass];assert(enc);[enc setRenderPipelineState:pipeline];[enc setFragmentTexture:stage?a:input atIndex:0];[enc setFragmentSamplerState:sampler atIndex:0];
        alignas(16) float values[12]={2,1,0,0,stage?0.f:1.f,0,stage?1.f:0.f,1,.5f};
        [enc setFragmentBytes:values length:sizeof(values) atIndex:0];[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[enc endEncoding];
    }
    copy=[cb blitCommandEncoder];for(int i=1;i<=2;i++)[copy copyFromTexture:i==1?a:b sourceSlice:0 sourceLevel:0 sourceOrigin:zero sourceSize:sz toBuffer:bytes destinationOffset:256*i destinationBytesPerRow:256 destinationBytesPerImage:256];[copy endEncoding];[cb commit];[cb waitUntilCompleted];if(cb.error)NSLog(@"%@",cb.error);assert(cb.status==MTLCommandBufferStatusCompleted);
    const unsigned char red[]={255,0,0,255,255,255,255,255},blue[]={0,0,255,255,255,255,255,255};assert(!memcmp((char*)bytes.contents+256,red,8)&&!memcmp((char*)bytes.contents+512,blue,8));puts("PASS native Metal two-pass readback: independent tint, shared library and pipeline");
} }
