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

@interface ObjectiveCExceptionStartEngine : AVAudioEngine
@end

@implementation ObjectiveCExceptionStartEngine
- (BOOL)startAndReturnError:(NSError **)outError {
    [NSException raise:NSInternalInconsistencyException format:@"Simulated start ObjC exception"];
    return NO;
}
@end

@interface CppExceptionStartEngine : AVAudioEngine
@end

@implementation CppExceptionStartEngine
- (BOOL)startAndReturnError:(NSError **)outError {
    throw std::runtime_error("Simulated start C++ exception");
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

AVAudioEngine *AudioFixtureObjectiveCExceptionStartEngine(void) {
    return [[ObjectiveCExceptionStartEngine alloc] init];
}

AVAudioEngine *AudioFixtureCppExceptionStartEngine(void) {
    return [[CppExceptionStartEngine alloc] init];
}

BOOL AudioFixtureHandlesNullOutputPointers(void) {
    BOOL engineResult = RemoteBuddyTryStartAudioEngine([[FailingAudioEngine alloc] init], nullptr);
    BOOL deviceResult = RemoteBuddyReadAudioUnitDevice(nullptr, nullptr);
    return !engineResult && !deviceResult;
}
