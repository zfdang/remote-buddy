#import "AudioExceptionGuard.h"
#import <os/log.h>
#include <exception>

static NSString *const RemoteBuddyAudioExceptionErrorDomain = @"com.zfdang.remote-buddy.audio-exception";

static NSError *MakeAudioExceptionError(NSInteger code, NSString *description, NSDictionary * _Nullable extraInfo) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey];
    if (extraInfo != nil) {
        [userInfo addEntriesFromDictionary:extraInfo];
    }
    return [NSError errorWithDomain:RemoteBuddyAudioExceptionErrorDomain code:code userInfo:userInfo];
}

// Only blocks defined in this file may execute inside the exception boundary.
static BOOL TryAudioOperationWithError(void (NS_NOESCAPE ^operation)(void), NSError * _Nullable * _Nullable outError) {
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
            if (outError != nullptr) {
                NSString *name = exception.name ?: @"NSException";
                NSString *reason = exception.reason ?: @"";
                NSString *description = reason.length > 0
                    ? [NSString stringWithFormat:@"%@: %@", name, reason]
                    : name;
                *outError = MakeAudioExceptionError(1, description, @{
                    @"ExceptionName": name,
                    @"ExceptionReason": reason,
                });
            }
            return NO;
        }
    } catch (const std::exception &exception) {
        const char *what = exception.what();
        os_log_error(
            OS_LOG_DEFAULT,
            "Audio operation threw C++ exception: %{public}s",
            what
        );
        if (outError != nullptr) {
            NSString *description = (what != nullptr && what[0] != '\0')
                ? [NSString stringWithUTF8String:what] ?: @"C++ std::exception"
                : @"C++ std::exception";
            *outError = MakeAudioExceptionError(2, description, nil);
        }
        return NO;
    } catch (...) {
        os_log_error(OS_LOG_DEFAULT, "Audio operation threw unknown C++ exception");
        if (outError != nullptr) {
            *outError = MakeAudioExceptionError(3, @"Unknown C++ exception", nil);
        }
        return NO;
    }
}

static BOOL TryAudioOperation(void (NS_NOESCAPE ^operation)(void)) {
    return TryAudioOperationWithError(operation, nullptr);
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

BOOL RemoteBuddyTryStartAudioEngine(AVAudioEngine *engine, NSError * _Nullable * _Nullable error) {
    __block BOOL started = NO;
    __block NSError *startError = nil;
    NSError *exceptionError = nil;
    BOOL completed = TryAudioOperationWithError(^{ started = [engine startAndReturnError:&startError]; }, &exceptionError);
    if (error != nullptr) {
        *error = completed ? startError : (startError ?: exceptionError);
    }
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

BOOL RemoteBuddyReadAudioUnitDevice(AudioUnit _Nullable unit, AudioDeviceID * _Nullable device) {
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
    if (device != nullptr) {
        *device = result;
    }
    return YES;
}
