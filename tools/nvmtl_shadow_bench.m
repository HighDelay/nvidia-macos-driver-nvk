#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static const char *shader =
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct ShadowArgs { uint cascade; uint phase; };\n"
    "vertex float4 caster(uint i [[vertex_id]], constant ShadowArgs &a [[buffer(0)]]) {"
    "  uint cell=i/6; uint corner=i%6; uint layer=cell/9216; cell%=9216;"
    "  float2 local=float2((corner==1 || corner==2 || corner==4) ? .76 : .08, (corner==2 || corner==4 || corner==5) "
    "? .78 : .06);"
    "  float2 offset=float2((7*a.cascade+3*layer)%19, (11*a.cascade+5*layer)%17)*.051;"
    "  float2 uv=(float2(cell%96,cell/96)+local+offset)/96.;"
    "  float z=.18+.065*float((cell*13+layer*7+a.cascade*3)%11)+.21*float(a.phase);"
    "  return float4(uv*2.-1.,z,1.); }\n"
    "vertex float4 screen(uint i [[vertex_id]]) { return float4(float2((i<<1)&2,i&2)*2.-1.,0,1); }\n"
    "fragment float4 flat(float4 p [[position]]) { return float4(.70,.62,.48,1.); }\n"
    "fragment float4 shade(float4 p [[position]], depth2d<float> a [[texture(0)]], depth2d<float> b [[texture(1)]],"
    "                         depth2d<float> c [[texture(2)]], depth2d<float> d [[texture(3)]]) {"
    "  constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);"
    "  float2 uv=p.xy/float2(3440.,1440.);"
    "  const float2 delta=float2(1.0/2048.0,1.0/2048.0);"
    "  float z=.37+.11*uv.y; float v=0.;"
    "  if(uv.x<.25) { v+=a.sample_compare(s,uv,z); v+=a.sample_compare(s,uv+delta,z); "
    "v+=a.sample_compare(s,uv-delta,z); }"
    "  else if(uv.x<.5) { v+=b.sample_compare(s,uv,z); v+=b.sample_compare(s,uv+delta,z); "
    "v+=b.sample_compare(s,uv-delta,z); }"
    "  else if(uv.x<.75) { v+=c.sample_compare(s,uv,z); v+=c.sample_compare(s,uv+delta,z); "
    "v+=c.sample_compare(s,uv-delta,z); }"
    "  else { v+=d.sample_compare(s,uv,z); v+=d.sample_compare(s,uv+delta,z); v+=d.sample_compare(s,uv-delta,z); }"
    "  return float4(float3(.70,.62,.48)*(.29+.71*v/3.),1.); }\n";

typedef struct {
    uint32_t cascade, phase;
} ShadowArgs;

static int compare_double(const void *a, const void *b)
{
    const double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static void draw_maps(id<MTLCommandBuffer> cb, NSArray<id<MTLTexture>> *maps, id<MTLRenderPipelineState> pipeline,
                      id<MTLDepthStencilState> depth, unsigned layers, unsigned phase)
{
    for (unsigned i = 0; i < maps.count; ++i) {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.depthAttachment.texture = maps[i];
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.storeAction = MTLStoreActionStore;
        pass.depthAttachment.clearDepth = 1.;
        id<MTLRenderCommandEncoder> encoder = [cb renderCommandEncoderWithDescriptor:pass];
        [encoder setRenderPipelineState:pipeline];
        [encoder setDepthStencilState:depth];
        ShadowArgs a = {i, phase};
        [encoder setVertexBytes:&a length:sizeof a atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:layers * 9216 * 6];
        [encoder endEncoding];
    }
}

static void draw_receiver(id<MTLCommandBuffer> cb, id<MTLTexture> output, NSArray<id<MTLTexture>> *maps,
                          id<MTLRenderPipelineState> pipeline, BOOL shadows)
{
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = output;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder = [cb renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:pipeline];
    if (shadows)
        for (unsigned i = 0; i < 4; ++i)
            [encoder setFragmentTexture:maps[i % maps.count] atIndex:i];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
}

static id<MTLRenderPipelineState> make_pipeline(id<MTLDevice> device, id<MTLLibrary> lib, NSString *v, NSString *f)
{
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:v];
    if (f) {
        d.fragmentFunction = [lib newFunctionWithName:f];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    } else
        d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    NSError *error = nil;
    id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!pipeline)
        fprintf(stderr, "Pipeline %s: %s\n", v.UTF8String, error.description.UTF8String);
    return pipeline;
}

static uint64_t fingerprint(id<MTLTexture> output)
{
    const unsigned width = (unsigned)output.width, height = (unsigned)output.height;
    uint8_t *pixels = malloc((size_t)width * height * 4);
    if (!pixels)
        exit(3);
    memset(pixels, 0, (size_t)width * height * 4);
    [output getBytes:pixels bytesPerRow:width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
    uint64_t hash = 14695981039346656037ull;
    for (size_t i = 0; i < (size_t)width * height * 4; ++i)
        hash = (hash ^ pixels[i]) * 1099511628211ull;
    free(pixels);
    return hash;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        alarm(65);
        if (argc != 4) {
            fprintf(stderr, "Usage: %s NVMTLDriver width height\n", argv[0]);
            return 2;
        }
        char *end;
        unsigned long width = strtoul(argv[2], &end, 10);
        if (*end || width < 512 || width > 4096)
            return 2;
        unsigned long height = strtoul(argv[3], &end, 10);
        if (*end || height < 512 || height > 4096)
            return 2;
        enum { layers = 16, cascades = 4 };
        void *plugin = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!plugin) {
            fprintf(stderr, "%s\n", dlerror());
            return 2;
        }
        io_service_t accel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
        if (!accel)
            return 2;
        id<MTLDevice> dev = ((id(*)(id, SEL, mach_port_t))objc_msgSend)(
            [NSClassFromString(@"NVMTLDevice") alloc], NSSelectorFromString(@"initWithAcceleratorPort:"), accel);
        IOObjectRelease(accel);
        if (!dev)
            return 2;
        NSError *error = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:@(shader) options:nil error:&error];
        if (!lib) {
            fprintf(stderr, "%s\n", error.description.UTF8String);
            return 2;
        }
        id<MTLRenderPipelineState> depth_pipe = make_pipeline(dev, lib, @"caster", nil);
        id<MTLRenderPipelineState> flat_pipe = make_pipeline(dev, lib, @"screen", @"flat");
        id<MTLRenderPipelineState> shade_pipe = make_pipeline(dev, lib, @"screen", @"shade");
        MTLDepthStencilDescriptor *state = [MTLDepthStencilDescriptor new];
        state.depthCompareFunction = MTLCompareFunctionLessEqual;
        state.depthWriteEnabled = YES;
        id<MTLDepthStencilState> depth = [dev newDepthStencilStateWithDescriptor:state];
        id<MTLCommandQueue> queue = [dev newCommandQueue];
        if (!queue || !depth || !depth_pipe || !flat_pipe || !shade_pipe)
            return 2;
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                                                                      width:width
                                                                                     height:height
                                                                                  mipmapped:NO];
        td.storageMode = MTLStorageModePrivate;
        td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        NSMutableArray<id<MTLTexture>> *maps = [NSMutableArray new];
        for (unsigned i = 0; i < cascades; ++i) {
            id<MTLTexture> map = [dev newTextureWithDescriptor:td];
            if (!map)
                return 2;
            [maps addObject:map];
        }
        MTLTextureDescriptor *out = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                       width:3440
                                                                                      height:1440
                                                                                   mipmapped:NO];
        out.storageMode = MTLStorageModePrivate;
        out.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> output = [dev newTextureWithDescriptor:out];
        if (!output)
            return 2;
        id<MTLCommandBuffer> setup = [queue commandBuffer];
        draw_maps(setup, maps, depth_pipe, depth, layers, 0);
        [setup commit];
        [setup waitUntilCompleted];
        if (setup.status != MTLCommandBufferStatusCompleted)
            return 3;
        enum { frames = 15, warmup = 4 };
        uint64_t hashes[3] = {0};
        puts("width,height,mode,frames,wall_median_ms,gpu_median_ms,pixel_hash");
        for (unsigned mode = 0; mode < 3; ++mode) {
            double wall[frames], gpu[frames];
            unsigned n = 0;
            for (int frame = -warmup; frame < frames; ++frame)
                @autoreleasepool {
                    const uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                    id<MTLCommandBuffer> cb = [queue commandBuffer];
                    if (mode == 2)
                        draw_maps(cb, maps, depth_pipe, depth, layers, 0);
                    draw_receiver(cb, output, maps, mode ? shade_pipe : flat_pipe, mode != 0);
                    [cb commit];
                    [cb waitUntilCompleted];
                    if (cb.status != MTLCommandBufferStatusCompleted) {
                        fprintf(stderr, "Render failed: %s\n", cb.error.description.UTF8String);
                        return 3;
                    }
                    if (frame >= 0) {
                        wall[frame] = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6;
                        if (cb.GPUEndTime > cb.GPUStartTime)
                            gpu[n++] = (cb.GPUEndTime - cb.GPUStartTime) * 1e3;
                    }
                }
            if (n != frames) {
                fprintf(stderr, "Expected %d GPU timestamps, got %u\n", frames, n);
                return 3;
            }
            qsort(wall, frames, sizeof(double), compare_double);
            qsort(gpu, n, sizeof(double), compare_double);
            hashes[mode] = fingerprint(output);
            printf("%lu,%lu,%s,%u,%.3f,%.3f,%016llx\n", width, height,
                   mode == 0   ? "unshadowed"
                   : mode == 1 ? "cached"
                               : "dynamic",
                   frames, wall[frames / 2], gpu[n / 2], (unsigned long long)hashes[mode]);
            fflush(stdout);
        }
        if (!hashes[0] || !hashes[1] || hashes[0] == hashes[1] || hashes[1] != hashes[2]) {
            fprintf(stderr, "Pixel oracle failed\n");
            return 4;
        }
        uint64_t expected[2] = {0};
        for (unsigned phase = 0; phase < 2; ++phase) {
            id<MTLCommandBuffer> producer = [queue commandBuffer];
            draw_maps(producer, maps, depth_pipe, depth, layers, phase);
            [producer commit];
            [producer waitUntilCompleted];
            if (producer.status != MTLCommandBufferStatusCompleted)
                return 3;
            id<MTLCommandBuffer> consumer = [queue commandBuffer];
            draw_receiver(consumer, output, maps, shade_pipe, YES);
            [consumer commit];
            [consumer waitUntilCompleted];
            if (consumer.status != MTLCommandBufferStatusCompleted)
                return 3;
            expected[phase] = fingerprint(output);
        }
        if (!expected[1] || !expected[0] || expected[0] == expected[1])
            return 4;
        for (unsigned phase = 0; phase < 4; ++phase) {
            id<MTLCommandBuffer> frame = [queue commandBuffer];
            draw_maps(frame, maps, depth_pipe, depth, layers, phase % 2);
            draw_receiver(frame, output, maps, shade_pipe, YES);
            [frame commit];
            [frame waitUntilCompleted];
            if (frame.status != MTLCommandBufferStatusCompleted || fingerprint(output) != expected[phase % 2]) {
                fprintf(stderr, "Alternating shadow-map oracle failed for frame %u\n", phase);
                return 4;
            }
        }
        fprintf(stderr, "PASS: alternating depth writes agree with separately fenced shadow maps\n");
        return 0;
    }
}
