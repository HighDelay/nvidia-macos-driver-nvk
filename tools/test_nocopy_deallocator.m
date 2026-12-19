#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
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
static Result results[2];
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "Setup failed: %s\n", #x); exit(2); } } while (0)

static int check(id<MTLDevice> device, size_t size, BOOL managed) {
    mach_vm_address_t address = 0;
    REQUIRE(mach_vm_map(mach_task_self(), &address, size, size - 1, VM_FLAGS_ANYWHERE,
                        MACH_PORT_NULL, 0, FALSE, VM_PROT_READ | VM_PROT_WRITE,
                        VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE) == KERN_SUCCESS);
    void *original = (void *)(uintptr_t)address;
    memset(original, 0xa5, size);
    Result *r = &results[managed ? 1 : 0];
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
        if (atomic_load(&r->calls)) { fprintf(stderr, "Early deallocation\n"); return 1; }
    }
    for (int i = 0; i < 100 && !atomic_load(&r->calls); ++i) usleep(10000);
    unsigned calls = atomic_load(&r->calls);
    BOOL same = atomic_load(&r->pointer) == address;
    size_t length = atomic_load(&r->length);
    printf("%s calls=%u original pointer=%s length=%zu expected=%zu\n",
           managed ? "managed" : "shared", calls, same ? "yes" : "no", length, size);
    if (calls == 1) REQUIRE(mach_vm_deallocate(mach_task_self(), address, size) == KERN_SUCCESS);
    return calls != 1 || !same || length != size;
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
        int failed = check(device, size, NO);
        return failed | check(device, size, YES);
    }
}
