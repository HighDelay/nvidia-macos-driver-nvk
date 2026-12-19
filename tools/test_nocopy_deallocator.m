#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#include <vulkan/vulkan_core.h>
#include "../plugin/nvmtl_vk.h"
#include <dlfcn.h>
#include <mach/mach_vm.h>
#include <stdatomic.h>
#include <unistd.h>

@interface NSObject (DriverTest)
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end

typedef struct {
    atomic_uint calls;
    atomic_uintptr_t pointer;
    atomic_size_t length;
} Result;
static Result results[5];
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "Setup failed: %s\n", #x); exit(2); } } while (0)

static int check(id<MTLDevice> device, size_t size, BOOL managed, id<MTLCommandQueue> queue, void *split) {
    mach_vm_address_t address = 0;
    REQUIRE(mach_vm_map(mach_task_self(), &address, size, size - 1, VM_FLAGS_ANYWHERE,
                        MACH_PORT_NULL, 0, FALSE, VM_PROT_READ | VM_PROT_WRITE,
                        VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE) == KERN_SUCCESS);
    void *original = (void *)(uintptr_t)address;
    for (size_t i = 0; i < size; ++i) ((uint8_t *)original)[i] = (uint8_t)(13 * i + 7 * managed + 1);
    Result *r = &results[split ? 4 : (queue ? 2 : 0) + managed];
    nvk_cmdbuf pending;
    nvmtl_inflight *flight = NULL;
    __typeof__(&nvmtl_vk_submit_finish) finish = NULL;
    __typeof__(&nvmtl_vk_inflight_free) dispose = NULL;
    enum { copies = 32 };
    id<MTLCommandBuffer> commands = nil;
    id<MTLBuffer> destination = nil;
    @autoreleasepool {
        MTLResourceOptions mode = managed ? MTLResourceStorageModeManaged : MTLResourceStorageModeShared;
        id<MTLBuffer> buffer __attribute__((objc_precise_lifetime)) =
            [device newBufferWithBytesNoCopy:original length:size options:mode
                deallocator:^(void *p, NSUInteger n) {
                    atomic_store(&r->pointer, (uintptr_t)p);
                    atomic_store(&r->length, n);
                    atomic_fetch_add(&r->calls, 1);
                }];
        REQUIRE(buffer && buffer.contents == original && buffer.length == size);
        REQUIRE(buffer.storageMode == (managed ? MTLStorageModeManaged : MTLStorageModeShared));
        if (managed) [buffer didModifyRange:NSMakeRange(0, size)];
        if (queue) {
            commands = [queue commandBuffer];
            destination = [device newBufferWithLength:copies * size options:MTLResourceStorageModeShared];
            id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
            REQUIRE(commands.retainedReferences && destination && blit);
            for (NSUInteger i = 0; i < copies; ++i)
                [blit copyFromBuffer:buffer sourceOffset:0 toBuffer:destination destinationOffset:i * size size:size];
            [blit endEncoding];
            [commands commit];
            [commands waitUntilScheduled];
        }
        if (split) {
            __typeof__(&nvmtl_vk_cmd_begin) begin = dlsym(split, "nvmtl_vk_cmd_begin");
            __typeof__(&nvmtl_vk_inflight_new) create = dlsym(split, "nvmtl_vk_inflight_new");
            __typeof__(&nvmtl_vk_submit_begin_at) submit = dlsym(split, "nvmtl_vk_submit_begin_at");
            finish = dlsym(split, "nvmtl_vk_submit_finish");
            dispose = dlsym(split, "nvmtl_vk_inflight_free");
            REQUIRE(begin && create && submit && finish && dispose);
            flight = create();
            REQUIRE(flight && begin(NULL, &pending) == 0 && submit(&pending, flight, __func__) == 0);
        }
        REQUIRE(!atomic_load(&r->calls));
    }
    BOOL early = NO;
    if (split) {
        early = atomic_load(&r->calls) != 0;
        REQUIRE(finish(flight) == 0);
        dispose(flight);
        printf("split submission callback before finish=%d ", early);
    }
    if (queue) {
        unsigned callsAtRelease = atomic_load(&r->calls);
        BOOL pending = commands.status == MTLCommandBufferStatusScheduled;
        [commands waitUntilCompleted];
        REQUIRE(commands.status == MTLCommandBufferStatusCompleted && destination.contents);
        const uint8_t *bytes = destination.contents;
        for (NSUInteger i = 0; i < copies; ++i)
            REQUIRE(!memcmp(bytes + i * size, original, size));
        printf("blit copies=%d scheduled_at_release=%d callbacks_at_release=%u ", copies, pending, callsAtRelease);
        commands = nil;
    }
    for (int i = 0; i < 100 && !atomic_load(&r->calls); ++i) usleep(10000);
    unsigned calls = atomic_load(&r->calls);
    BOOL same = atomic_load(&r->pointer) == address;
    size_t length = atomic_load(&r->length);
    printf("%s calls=%u original pointer=%s length=%zu expected=%zu\n",
           managed ? "managed" : "shared", calls, same ? "yes" : "no", length, size);
    if (calls == 1) REQUIRE(mach_vm_deallocate(mach_task_self(), address, size) == KERN_SUCCESS);
    return early || calls != 1 || !same || length != size;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        REQUIRE(argc == 2 && !NSClassFromString(@"NVMTLDevice"));
        void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
        io_service_t port = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
        REQUIRE(port);
        id<MTLDevice> device = [[NSClassFromString(@"NVMTLDevice") alloc] initWithAcceleratorPort:port];
        IOObjectRelease(port);
        REQUIRE(device);
        size_t (*alignment)(void) = dlsym(lib, "nvmtl_vk_host_import_align");
        REQUIRE(alignment && alignment());
        size_t size = MAX(alignment(), (size_t)65536);
        REQUIRE(size <= 1024 * 1024 && !(size & (size - 1)) && size % getpagesize() == 0);
        id<MTLCommandQueue> queue = [device newCommandQueue];
        REQUIRE(queue);
        int failed = check(device, size, NO, nil, NULL);
        failed |= check(device, size, YES, nil, NULL);
        failed |= check(device, size, NO, queue, NULL);
        failed |= check(device, size, YES, queue, NULL);
        failed |= check(device, size, NO, nil, lib);
        for (unsigned i = 0; i < 5; ++i) failed |= atomic_load(&results[i].calls) != 1;
        return failed;
    }
}
