// Exercise the exception boundary without touching a microphone.
#import "../desktop/mac/Microphone.h"

@interface TestInput : NSObject
@property BOOL reject;
@end
@implementation TestInput
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)size
                 format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)block {
    NSCAssert(bus == 0 && size == 2048 && format == nil && block, @"Unexpected tap configuration");
    if (self.reject) [NSException raise:NSInvalidArgumentException format:@"Simulated audio route change"];
}
@end

int main(void) {
    @autoreleasepool {
        TestInput *input = [TestInput new];
        AVAudioNodeTapBlock receive = ^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {};
        input.reject = YES;
        if (JunoInstallTap((id)input, 2048, receive)) return 1;
        input.reject = NO;
        if (!JunoInstallTap((id)input, 2048, receive)) return 2;
    }
    return 0;
}
