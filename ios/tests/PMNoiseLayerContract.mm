#import "PMNoiseInstalled.hpp"
#import "../PhiMod/Sources/PMNoiseSource.h"
#include <cassert>
#include <cstdio>
#include <algorithm>
// Runs the shipping decoders together, never passes a UIKit/final drawable.
// Check the source clock, UV dimensions, layer selection and actual mask bytes
// before Metal availability is considered by the separate pixel test.
int main(int argc,char **argv){ @autoreleasepool {try{
    assert(argc==2);NSString *root=[NSString stringWithUTF8String:argv[1]];
    NSError *error=nil;auto chart=PMNoiseLoad(root,nil,nil,&error);if(!chart)NSLog(@"%@",error);assert(chart);
    NSData *data=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"source.rpe.json"]];
    NSDictionary *src=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert(chart->layers.size()==1);auto skin=pmnoise::gpu::loadInstalled(root,src[@"noiseAreaLayers"][0]);
    pmnoise::Frame f;pmnoise::frame(*chart,0,0,8,4,f);auto dims=skin.graph.mask.dims({8,4});assert(dims.first==f.mask.width && dims.second==f.mask.height);
    bool clear=false,disabled=false;for(size_t i=0;i<f.mask.rgba.size();i+=4){auto pix=f.mask.rgba[i];clear|=pix==0;disabled|=pix==4;assert(pix==4||pix==0);} assert(clear&&disabled);
    auto first=f.mask.rgba;pmnoise::frame(*chart,0,2,8,4,f);for(size_t i=0;i<f.mask.rgba.size();i+=4)assert(f.mask.rgba[i]==0);
    pmnoise::frame(*chart,0,0,8,4,f);assert(first==f.mask.rgba && skin.graph.draws.size()==5);puts("PASS source -> declared skin -> viewport mask, disappearance and seek");return 0;
} catch(const std::exception &e){fprintf(stderr,"%s\n",e.what());return 1;} } }
