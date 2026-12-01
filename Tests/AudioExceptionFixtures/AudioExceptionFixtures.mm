#import "AudioExceptionFixtures.h"
#import "AudioExceptionGuard.h"
#include <stdexcept>

@interface ExceptionAudioPlayer : AVAudioPlayerNode
@end

@implementation ExceptionAudioPlayer
- (void)play {
    [NSException raise:NSInvalidArgumentException format:@"Simulated invalid player state"];
}
@end

@interface FailingAudioEngine : AVAudioEngine
@end

@implementation FailingAudioEngine
- (void)prepare {
    throw std::runtime_error("Simulated engine preparation failure");
}
- (BOOL)startAndReturnError:(NSError **)outError {
    if (outError) {
        *outError = [NSError errorWithDomain:@"test.audio.start" code:73 userInfo:nil];
    }
    return NO;
}
@end

BOOL AudioFixtureCatchesCppException(void) {
    return !RemoteBuddyTryPrepareAudioEngine([[FailingAudioEngine alloc] init]);
}

BOOL AudioFixtureCatchesObjectiveCException(void) {
    return !RemoteBuddyTryPlayAudioPlayerNode([[ExceptionAudioPlayer alloc] init]);
}

AVAudioEngine *AudioFixtureFailingStartEngine(void) {
    return [[FailingAudioEngine alloc] init];
}
