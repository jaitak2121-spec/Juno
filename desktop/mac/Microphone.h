#import <AVFoundation/AVFoundation.h>

BOOL JunoInstallTap(AVAudioInputNode * _Nonnull input, AVAudioFrameCount size,
                    AVAudioNodeTapBlock _Nonnull receive);
