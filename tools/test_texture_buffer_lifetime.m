#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#import <objc/message.h>
#include <dlfcn.h>

@interface NSObject (DriverTest)
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end

enum { batch = 12, batches = 45, getter = 1, purge = 2 };
typedef void *(*BorrowedBuffer)(id, SEL);

static __attribute__((noinline)) void runBatch(id<MTLDevice> device, unsigned mode, __weak id *refs) {
    id<MTLBuffer> buffers[batch] = {nil};
    id<MTLTexture> textures[batch] = {nil};
    @autoreleasepool {
        for (int i = 0; i < batch; ++i) {
            NSUInteger bytes = i % 2 ? 16384 : 8192;
            buffers[i] = [device newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            MTLTextureDescriptor *desc = [MTLTextureDescriptor
                textureBufferDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:bytes / 4
                resourceOptions:MTLResourceStorageModePrivate
                usage:MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite];
            textures[i] = [buffers[i] newTextureWithDescriptor:desc offset:0 bytesPerRow:bytes];
            if (!textures[i]) { fprintf(stderr, "Texture allocation failed\n"); exit(2); }
            refs[i] = buffers[i];
        }
    }
    for (int i = 0; i < batch; ++i) {
        if (mode & getter) {
            void *actual = ((BorrowedBuffer)objc_msgSend)(textures[i], @selector(buffer));
            if (actual != (__bridge void *)buffers[i]) { fprintf(stderr, "Wrong buffer\n"); exit(1); }
        }
        if (mode & purge) [buffers[i] setPurgeableState:MTLPurgeableStateEmpty];
    }
}

static int live(__weak id *refs) {
    int n = 0;
    for (int i = 0; i < batch * batches; ++i) n += refs[i] != nil;
    return n;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2 || NSClassFromString(@"NVMTLDevice")) return 2;
        if (!dlopen(argv[1], RTLD_NOW | RTLD_LOCAL)) { fprintf(stderr, "%s\n", dlerror()); return 2; }
        io_service_t port = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
        if (!port) { fprintf(stderr, "NVAccel unavailable\n"); return 2; }
        id<MTLDevice> device = [[NSClassFromString(@"NVMTLDevice") alloc] initWithAcceleratorPort:port];
        IOObjectRelease(port);
        if (!device) { fprintf(stderr, "Device initialization failed\n"); return 2; }

        int failed = 0;
        for (unsigned mode = 0; mode < 4; ++mode) {
            __weak id refs[batch * batches] = {nil};
            int before;
            @autoreleasepool {
                for (int i = 0; i < batches; ++i) runBatch(device, mode, refs + i * batch);
                before = live(refs);
            }
            int after = live(refs);
            printf("getter=%d purge=%d buffers before/after pool drain: %d/%d\n",
                   !!(mode & getter), !!(mode & purge), before, after);
            if (before || after) failed = 1;
        }
        return failed;
    }
}
