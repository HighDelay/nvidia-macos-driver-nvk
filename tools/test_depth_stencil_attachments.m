// Exercise NVMTL depth/stencil attachment validation on a process-local candidate plugin.
// clang -fobjc-arc -framework Foundation -framework Metal -framework IOKit \
//   tools/test_depth_stencil_attachments.m -o /tmp/test_depth_stencil_attachments
// /tmp/test_depth_stencil_attachments /absolute/path/to/NVMTLDriver
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void require(BOOL value, NSString *message) {
    if (!value) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(2);
    }
}

static id<MTLTexture> makeTexture(id<MTLDevice> device, MTLPixelFormat format,
                                  NSUInteger width, NSUInteger height, BOOL mipmapped) {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                                          width:width
                                                                                         height:height
                                                                                      mipmapped:mipmapped];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView;
    descriptor.storageMode = MTLStorageModePrivate;
    return [device newTextureWithDescriptor:descriptor];
}

static BOOL runCase(id<MTLDevice> device, id<MTLCommandQueue> queue,
                    id<MTLTexture> depth, id<MTLTexture> stencil,
                    MTLPixelFormat depthFormat, MTLPixelFormat stencilFormat,
                    NSString *label, BOOL expectRefusal) {
    NSError *error = nil;
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct V { float4 p [[position]]; };\n"
        "vertex V vs(uint i [[vertex_id]]) { float2 p[3]={{-1,-1},{3,-1},{-1,3}}; V o; o.p=float4(p[i],0.25,1); return o; }\n"
        "fragment float4 fs() { return float4(0,1,0,1); }";
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
    require(library != nil, [NSString stringWithFormat:@"%@ shader compilation", label]);

    MTLRenderPipelineDescriptor *pipelineDescriptor = [MTLRenderPipelineDescriptor new];
    pipelineDescriptor.vertexFunction = [library newFunctionWithName:@"vs"];
    pipelineDescriptor.fragmentFunction = [library newFunctionWithName:@"fs"];
    pipelineDescriptor.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    pipelineDescriptor.depthAttachmentPixelFormat = depthFormat;
    pipelineDescriptor.stencilAttachmentPixelFormat = stencilFormat;
    id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:pipelineDescriptor error:&error];
    require(pipeline != nil, [NSString stringWithFormat:@"%@ pipeline creation: %@", label, error.description]);

    MTLStencilDescriptor *writeStencil = [MTLStencilDescriptor new];
    writeStencil.stencilCompareFunction = MTLCompareFunctionAlways;
    writeStencil.stencilFailureOperation = MTLStencilOperationKeep;
    writeStencil.depthFailureOperation = MTLStencilOperationKeep;
    writeStencil.depthStencilPassOperation = MTLStencilOperationReplace;
    writeStencil.readMask = 0xff;
    writeStencil.writeMask = 0xff;
    MTLDepthStencilDescriptor *writeDescriptor = [MTLDepthStencilDescriptor new];
    writeDescriptor.depthCompareFunction = MTLCompareFunctionAlways;
    writeDescriptor.depthWriteEnabled = NO;
    writeDescriptor.frontFaceStencil = writeStencil;
    writeDescriptor.backFaceStencil = writeStencil;
    id<MTLDepthStencilState> writeState = [device newDepthStencilStateWithDescriptor:writeDescriptor];
    require(writeState != nil, @"create stencil write state");

    MTLStencilDescriptor *testStencil = [MTLStencilDescriptor new];
    testStencil.stencilCompareFunction = MTLCompareFunctionEqual;
    testStencil.stencilFailureOperation = MTLStencilOperationKeep;
    testStencil.depthFailureOperation = MTLStencilOperationKeep;
    testStencil.depthStencilPassOperation = MTLStencilOperationKeep;
    testStencil.readMask = 0xff;
    testStencil.writeMask = 0;
    MTLDepthStencilDescriptor *testDescriptor = [MTLDepthStencilDescriptor new];
    testDescriptor.depthCompareFunction = MTLCompareFunctionAlways;
    testDescriptor.depthWriteEnabled = NO;
    testDescriptor.frontFaceStencil = testStencil;
    testDescriptor.backFaceStencil = testStencil;
    id<MTLDepthStencilState> testState = [device newDepthStencilStateWithDescriptor:testDescriptor];
    require(testState != nil, @"create stencil test state");

    id<MTLTexture> color = makeTexture(device, MTLPixelFormatRGBA8Unorm, 4, 4, NO);
    require(color != nil, @"create color target");
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = color;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(1,0,0,1);
    pass.depthAttachment.texture = depth;
    pass.depthAttachment.loadAction = MTLLoadActionClear;
    pass.depthAttachment.storeAction = MTLStoreActionStore;
    pass.depthAttachment.clearDepth = 1;
    pass.stencilAttachment.texture = stencil;
    pass.stencilAttachment.loadAction = MTLLoadActionClear;
    pass.stencilAttachment.storeAction = MTLStoreActionStore;
    pass.stencilAttachment.clearStencil = 0;

    id<MTLCommandBuffer> commandBuffer = [queue commandBuffer];
    commandBuffer.label = label;
    id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
    require(encoder != nil, [NSString stringWithFormat:@"%@ render encoder", label]);
    [encoder setRenderPipelineState:pipeline];
    [encoder setDepthStencilState:writeState];
    [encoder setStencilReferenceValue:0x5a];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];

    pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
    pass.depthAttachment.loadAction = MTLLoadActionLoad;
    pass.stencilAttachment.loadAction = MTLLoadActionLoad;
    id<MTLRenderCommandEncoder> testEncoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
    require(testEncoder != nil, [NSString stringWithFormat:@"%@ test encoder", label]);
    [testEncoder setRenderPipelineState:pipeline];
    [testEncoder setDepthStencilState:testState];
    [testEncoder setStencilReferenceValue:0x5a];
    [testEncoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [testEncoder endEncoding];
    [commandBuffer commit];
    [commandBuffer waitUntilCompleted];

    if (expectRefusal) {
        NSString *detail = commandBuffer.error.localizedDescription ?: @"";
        BOOL refused = commandBuffer.status == MTLCommandBufferStatusError &&
            [detail containsString:@"separate backing images or nonmatching views are unsupported"];
        printf("%s status=%lu error=%s %s\n", label.UTF8String, (unsigned long)commandBuffer.status,
               detail.UTF8String, refused ? "EXPECTED REFUSAL PASS" : "EXPECTED REFUSAL FAIL");
        return refused;
    }

    if (commandBuffer.status != MTLCommandBufferStatusCompleted) {
        fprintf(stderr, "%s command failed: %s\n", label.UTF8String, commandBuffer.error.description.UTF8String);
        return NO;
    }
    uint8_t pixel[4] = {0};
    [color getBytes:pixel bytesPerRow:16 fromRegion:MTLRegionMake2D(2,2,1,1) mipmapLevel:0];
    BOOL passed = pixel[0] == 0 && pixel[1] == 255 && pixel[2] == 0 && pixel[3] == 255;
    printf("%s center=%u,%u,%u,%u %s\n", label.UTF8String, pixel[0], pixel[1], pixel[2], pixel[3],
           passed ? "PASS" : "FAIL");
    return passed;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        require(argc == 2, @"usage: test_depth_stencil_attachments /path/to/candidate/NVMTLDriver");
        require(dlopen(argv[1], RTLD_NOW | RTLD_LOCAL) != NULL,
                [NSString stringWithFormat:@"load candidate plugin: %s", dlerror()]);
        io_service_t accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
        require(accelerator != IO_OBJECT_NULL, @"find NVAccel for isolated device");
        id<MTLDevice> device = ((id (*)(id, SEL, mach_port_t))objc_msgSend)(
            [NSClassFromString(@"NVMTLDevice") alloc], NSSelectorFromString(@"initWithAcceleratorPort:"), accelerator);
        IOObjectRelease(accelerator);
        require(device != nil, @"create isolated candidate MTLDevice");
        id<MTLCommandQueue> queue = [device newCommandQueue];
        require(queue != nil, @"create command queue");
        printf("device=%s familyApple2=%d familyMac2=%d\n", device.name.UTF8String,
               [device supportsFamily:MTLGPUFamilyApple2], [device supportsFamily:MTLGPUFamilyMac2]);

        id<MTLTexture> combined = makeTexture(device, MTLPixelFormatDepth32Float_Stencil8, 4, 4, YES);
        require(combined != nil, @"create combined depth/stencil texture");
        BOOL combinedPassed = runCase(device, queue, combined, combined,
            MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatDepth32Float_Stencil8,
            @"combined-texture", NO);

        id<MTLTexture> stencilView = [combined newTextureViewWithPixelFormat:MTLPixelFormatX32_Stencil8];
        require(stencilView != nil, @"create stencil aspect view of combined backing");
        BOOL sameBackingPassed = runCase(device, queue, combined, stencilView,
            MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatX32_Stencil8,
            @"same-backing-stencil-view", NO);

        id<MTLTexture> otherMipStencilView = [combined newTextureViewWithPixelFormat:MTLPixelFormatX32_Stencil8
                                                                           textureType:MTLTextureType2D
                                                                                levels:NSMakeRange(1, 1)
                                                                                slices:NSMakeRange(0, 1)];
        require(otherMipStencilView != nil, @"create mismatched-mip stencil view");
        BOOL mismatchedViewRefused = runCase(device, queue, combined, otherMipStencilView,
            MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatX32_Stencil8,
            @"same-backing-mismatched-mip", YES);

        id<MTLTexture> otherCombined = makeTexture(device, MTLPixelFormatDepth32Float_Stencil8, 4, 4, NO);
        require(otherCombined != nil, @"create second combined depth/stencil backing");
        id<MTLTexture> otherStencilView = [otherCombined newTextureViewWithPixelFormat:MTLPixelFormatX32_Stencil8];
        require(otherStencilView != nil, @"create stencil view of separate backing");
        BOOL separateRefused = runCase(device, queue, combined, otherStencilView,
            MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatX32_Stencil8,
            @"separate-backing", YES);

        printf("summary combined=%s same-backing-view=%s mismatched-view-refused=%s separate-backing-refused=%s\n",
               combinedPassed ? "PASS" : "FAIL", sameBackingPassed ? "PASS" : "FAIL",
               mismatchedViewRefused ? "PASS" : "FAIL", separateRefused ? "PASS" : "FAIL");
        return combinedPassed && sameBackingPassed && mismatchedViewRefused && separateRefused ? 0 : 1;
    }
}
