#ifndef CPRIVATE_H
#define CPRIVATE_H

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

// Apple シリコンの Mac で、外付けモニターと I2C（DDC/CI）で話すための IOKit の関数。
// Apple は公開していないが、MonitorControl や m1ddc が同じものを使っている。

typedef CFTypeRef IOAVServiceRef;

IOAVServiceRef IOAVServiceCreateWithService(CFAllocatorRef allocator, io_service_t service) CF_RETURNS_RETAINED;
IOReturn IOAVServiceReadI2C(IOAVServiceRef service, uint32_t chipAddress, uint32_t offset, void *outputBuffer, uint32_t outputBufferSize);
IOReturn IOAVServiceWriteI2C(IOAVServiceRef service, uint32_t chipAddress, uint32_t dataAddress, void *inputBuffer, uint32_t inputBufferSize);
IOReturn IOAVServiceCopyEDID(IOAVServiceRef service, CFDataRef *edid);

#endif
