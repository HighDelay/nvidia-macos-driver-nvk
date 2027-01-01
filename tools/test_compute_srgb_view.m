#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdint.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (ComputeViewProbe)
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end

static void require(BOOL ok, const char *what) {
    if (!ok) { fprintf(stderr, "Failed: %s\n", what); exit(2); }
}

static unsigned run(id<MTLDevice> device, id<MTLCommandQueue> queue,
                    id<MTLComputePipelineState> pipeline, BOOL bgra, BOOL textureFirst) {
    enum { width = 64, height = 8, row = width * 4, bytes = row * height };
    MTLSize size = MTLSizeMake(width, height, 1);
    MTLOrigin origin = MTLOriginMake(0, 0, 0);
    MTLPixelFormat fmt = bgra ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm_sRGB;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
        width:2 * width height:2 * height mipmapped:YES];
    desc.storageMode = MTLStorageModePrivate;
    desc.textureType = MTLTextureType2DArray;
    desc.arrayLength = 2;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView;
    id<MTLTexture> base = [device newTextureWithDescriptor:desc];
    id<MTLTexture> view = [base newTextureViewWithPixelFormat:fmt textureType:MTLTextureType2D
        levels:NSMakeRange(1, 1) slices:NSMakeRange(1, 1)];
    require(view && view.width == width && view.height == height, "mip 1, slice 1");
    id<MTLBuffer> seed = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    id<MTLBuffer> result = [device newBufferWithLength:2 * bytes options:MTLResourceStorageModeShared];
    require(seed.contents && result.contents, "staging buffers");
    memset(seed.contents, 0x55, bytes);
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    for (unsigned i = 0; i < 2; i++)
        [blit copyFromBuffer:seed sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:bytes sourceSize:size
                   toTexture:base destinationSlice:i destinationLevel:1 destinationOrigin:origin];
    [blit endEncoding];

    id<MTLComputeCommandEncoder> encoder = [cb computeCommandEncoder];
    if (textureFirst) [encoder setTexture:view atIndex:4];
    [encoder setComputePipelineState:pipeline];
    if (!textureFirst) [encoder setTexture:view atIndex:4];
    [encoder dispatchThreads:MTLSizeMake(width / 2, height, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [encoder endEncoding];

    blit = [cb blitCommandEncoder];
    for (unsigned i = 0; i < 2; i++)
        [blit copyFromTexture:base sourceSlice:i sourceLevel:1 sourceOrigin:origin sourceSize:size
                     toBuffer:result destinationOffset:i * bytes destinationBytesPerRow:row destinationBytesPerImage:bytes];
    [blit endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    require(cb.status == MTLCommandBufferStatusCompleted && !cb.error, "GPU completion");

    const int rgba[] = {137, 188, 225, 128};
    const uint8_t *raw = result.contents;
    unsigned bad = 0;
    for (unsigned pixel = 0; pixel < 2 * width * height; pixel++) {
        BOOL touched = pixel >= width * height && pixel % width < width / 2;
        for (unsigned c = 0; c < 4; c++) {
            int expected = touched ? rgba[bgra && c < 3 ? 2 - c : c] : 0x55;
            bad += abs(raw[4 * pixel + c] - expected) > (touched ? 1 : 0);
        }
    }
    printf("%s %s, %u mismatched channels\n", bgra ? "BGRA" : "RGBA",
           textureFirst ? "texture first" : "pipeline first", bad);
    return bad;
}

int main(int argc, char **argv) { @autoreleasepool {
    require(argc == 2, "pass a private NVMTLDriver executable");
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    require(handle && dlsym(handle, "nvmtl_vk_cmd_blit_storage_twin"), "a driver with storage view support");
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
    require(service != IO_OBJECT_NULL, "NVAccel");
    id<MTLDevice> device = [[NSClassFromString(@"NVMTLDevice") alloc] initWithAcceleratorPort:service];
    IOObjectRelease(service);
    require(device != nil, "device");
    const char *image = class_getImageName([device class]);
    char actual[PATH_MAX], requested[PATH_MAX];
    require(image && realpath(image, actual) && realpath(argv[1], requested) && !strcmp(actual, requested), "driver path");
    NSError *error = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void paint(texture2d<float, access::write> dst [[texture(4)]], uint2 p [[thread_position_in_grid]])"
        "{ dst.write(float4(0.25f, 0.5f, 0.75f, 0.5f), p); }" options:nil error:&error];
    id<MTLComputePipelineState> pipeline = lib ?
        [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"paint"] error:&error] : nil;
    if (!pipeline) { NSLog(@"%@", error); return 2; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    require(queue != nil, "command queue");
    unsigned bad = 0;
    for (int bgra = 0; bgra < 2; bgra++)
        for (int first = 0; first < 2; first++) bad += run(device, queue, pipeline, bgra, first);
    return bad ? 1 : 0;
}}
