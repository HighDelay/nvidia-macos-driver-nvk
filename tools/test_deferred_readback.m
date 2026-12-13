#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <assert.h>
#import <IOKit/IOKitLib.h>
#import <objc/message.h>
#include <dlfcn.h>
static int deferred(id b) {
    Ivar v = class_getInstanceVariable(object_getClass(b), "_deferReadback");
    assert(v);
    return *(int *)((char *)(__bridge void *)b + ivar_getOffset(v));
}
static void finish(id<MTLCommandBuffer> c, id<MTLBlitCommandEncoder> e) {
    [e endEncoding];
    [c commit];
    [c waitUntilCompleted];
    assert(c.status == MTLCommandBufferStatusCompleted);
}
int main(int argc, char **argv) { @autoreleasepool {
        if (argc != 2) return 2;
        setenv("NVMTL_SHARED_VRAM", "1", 1);
        void *plugin = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!plugin) { fprintf(stderr, "%s\n", dlerror()); return 2; }
        io_service_t accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
        if (!accelerator) return 2;
        id<MTLDevice> device = ((id(*)(id,SEL,mach_port_t))objc_msgSend)([NSClassFromString(@"NVMTLDevice") alloc],
            NSSelectorFromString(@"initWithAcceleratorPort:"), accelerator);
        IOObjectRelease(accelerator);
        if (!device || strcmp(class_getImageName(object_getClass(device)),argv[1])) return 2;
    id<MTLDevice> d = device;
    id<MTLCommandQueue> q = [d newCommandQueue];
    const char *mode = getenv("NVMTL_DEFER_READBACK");
    BOOL enabled = mode && !strcmp(mode, "1");
    const size_t n = 262144;
    unsigned char *bytes = malloc(n);
    memset(bytes, 17, n);
    for (int early=0;early<2;early++) {
        id<MTLBuffer> b = [d newBufferWithBytes:bytes length:n options:MTLResourceStorageModeShared];
        assert(b && deferred(b)==enabled);
        unsigned char *ptr = early ? b.contents : NULL;
        if (early) assert(!memcmp(ptr,bytes,n));
        for (unsigned i=0;i<8;i++) {
            id<MTLCommandBuffer> c = [q commandBuffer];
            id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
            [e fillBuffer:b range:NSMakeRange(4096*i,4096) value:32+i];
            finish(c,e);
            if (early) assert(ptr[i*4096]==32+i);
        }
        if (!early) assert(deferred(b)==enabled);
        ptr = b.contents;
        assert(ptr && !deferred(b));
        for(size_t j=0;j<n;j++) assert(ptr[j]==(j<32768?32+j/4096:17));
        memset(ptr+65536,62,8192);
        id<MTLBuffer> dst = [d newBufferWithLength:n options:MTLResourceStorageModeShared];
        unsigned char *out = dst.contents;
        id<MTLCommandBuffer> c = [q commandBuffer];
        id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
        [e copyFromBuffer:b sourceOffset:0 toBuffer:dst destinationOffset:0 size:n];
        finish(c,e);
        assert(out[65536]==62 && out[73727]==62 && !memcmp(out,ptr,n));
    }
    void (*counts)(uint64_t *, uint64_t *, uint64_t *) = dlsym(plugin, "nvmtl_vk_cmd_counts");
    assert(counts);
    {
        id<MTLBuffer> b = [d newBufferWithBytes:bytes length:n options:MTLResourceStorageModeShared];
        assert(b && deferred(b)==enabled);
        id<MTLBuffer> dst = [d newBufferWithLength:n options:MTLResourceStorageModeShared];
        for (int pass=0;pass<2;pass++) {
            id<MTLCommandBuffer> c = [q commandBuffer];
            id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
            [e fillBuffer:b range:NSMakeRange(0,4096) value:90];
            finish(c,e);
        }
        uint64_t begun, before, after, abandoned;
        counts(&begun,&before,&abandoned);
        id<MTLCommandBuffer> c = [q commandBuffer];
        id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
        [e fillBuffer:b range:NSMakeRange(4096,4096) value:91];
        finish(c,e);
        counts(&begun,&after,&abandoned);
        assert(enabled ? after-before==1 : after-before>=2);
        assert(deferred(b)==enabled);
        [b didModifyRange:NSMakeRange(0,n)];
        assert(!deferred(b));
        c = [q commandBuffer];
        e = [c blitCommandEncoder];
        [e copyFromBuffer:b sourceOffset:0 toBuffer:dst destinationOffset:0 size:n];
        finish(c,e);
        unsigned char *out = dst.contents;
        for(size_t j=0;j<n;j++) assert(out[j]==(j<4096?90:j<8192?91:17));
        unsigned char *ptr = b.contents;
        for(size_t j=0;j<n;j++) assert(ptr[j]==out[j]);
    }
    free(bytes);
    puts("coherence passed");
}}
