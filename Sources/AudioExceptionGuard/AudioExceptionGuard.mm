#import "AudioExceptionGuard.h"
#import <os/log.h>
#include <exception>

// Only blocks defined in this file may execute inside the exception boundary.
static BOOL TryAudioOperation(void (NS_NOESCAPE ^operation)(void)) {
    try {
        @try {
            operation();
            return YES;
        } @catch (NSException *exception) {
            os_log_error(
                OS_LOG_DEFAULT,
                "Audio operation raised NSException %{public}@: %{public}@",
                exception.name,
                exception.reason
            );
            return NO;
        }
    } catch (const std::exception &exception) {
        os_log_error(
            OS_LOG_DEFAULT,
            "Audio operation threw C++ exception: %{public}s",
            exception.what()
        );
        return NO;
    } catch (...) {
        os_log_error(OS_LOG_DEFAULT, "Audio operation threw unknown C++ exception");
        return NO;
    }
}

BOOL RemoteBuddyTryPlayAudioPlayerNode(AVAudioPlayerNode *player) {
    return TryAudioOperation(^{ [player play]; });
}

BOOL RemoteBuddyTryStopAudioPlayerNode(AVAudioPlayerNode *player) {
    return TryAudioOperation(^{ [player stop]; });
}

BOOL RemoteBuddyTryResetAudioPlayerNode(AVAudioPlayerNode *player) {
    return TryAudioOperation(^{
        [player stop];
        [player reset];
    });
}

BOOL RemoteBuddyTryScheduleAudioPlayerBuffer(
    AVAudioPlayerNode *player, AVAudioPCMBuffer *buffer, AVAudioPlayerNodeCompletionHandler completion
) {
    return TryAudioOperation(^{
        [player scheduleBuffer:buffer atTime:nil options:0
            completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:completion];
    });
}

AudioUnit RemoteBuddyAudioEngineOutputUnit(AVAudioEngine *engine) {
    __block AudioUnit outputUnit = nullptr;
    TryAudioOperation(^{ outputUnit = engine.outputNode.audioUnit; });
    return outputUnit;
}

BOOL RemoteBuddyTryAttachAudioPlayer(AVAudioEngine *engine, AVAudioPlayerNode *player) {
    return TryAudioOperation(^{ [engine attachNode:player]; });
}

BOOL RemoteBuddyTryConnectAudioPlayer(AVAudioEngine *engine, AVAudioPlayerNode *player, AVAudioFormat *format) {
    return TryAudioOperation(^{ [engine connect:player to:engine.mainMixerNode format:format]; });
}

BOOL RemoteBuddyTryPrepareAudioEngine(AVAudioEngine *engine) {
    return TryAudioOperation(^{ [engine prepare]; });
}

BOOL RemoteBuddyTryStartAudioEngine(AVAudioEngine *engine, NSError **error) {
    __block BOOL started = NO;
    __block NSError *startError = nil;
    BOOL completed = TryAudioOperation(^{ started = [engine startAndReturnError:&startError]; });
    *error = startError;
    return completed && started;
}

BOOL RemoteBuddyTryStopAudioEngine(AVAudioEngine *engine) {
    return TryAudioOperation(^{ [engine stop]; });
}

AVAudioPCMBuffer *RemoteBuddyCreatePCMBuffer(AVAudioFormat *format, AVAudioFrameCount capacity) {
    __block AVAudioPCMBuffer *buffer = nil;
    TryAudioOperation(^{ buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:capacity]; });
    return buffer;
}

OSStatus RemoteBuddySelectAudioUnitDevice(AudioUnit unit, AudioDeviceID device) {
    __block OSStatus status = -1;
    TryAudioOperation(^{
        status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &device, sizeof(device));
    });
    return status;
}

BOOL RemoteBuddyReadAudioUnitDevice(AudioUnit unit, AudioDeviceID *device) {
    __block AudioDeviceID result = kAudioObjectUnknown;
    __block OSStatus status = -1;
    BOOL completed = TryAudioOperation(^{
        UInt32 size = sizeof(result);
        status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &result, &size);
    });
    if (!completed || status != noErr) {
        return NO;
    }
    *device = result;
    return YES;
}
