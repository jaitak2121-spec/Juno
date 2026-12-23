#import "Microphone.h"

// A route change during wake can invalidate a previously queried format.
// Use the current bus format. AVFAudio can raise an Objective-C exception
// here, which Swift do/catch cannot intercept. Discard the engine on failure.
BOOL JunoInstallTap(AVAudioInputNode *input, AVAudioFrameCount size,
                    AVAudioNodeTapBlock receive) {
    @try {
        [input installTapOnBus:0 bufferSize:size format:nil block:receive];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
