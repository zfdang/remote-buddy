#import <AVFAudio/AVFAudio.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

FOUNDATION_EXPORT BOOL RemoteBuddyTryPlayAudioPlayerNode(AVAudioPlayerNode *player);
FOUNDATION_EXPORT BOOL RemoteBuddyTryStopAudioPlayerNode(AVAudioPlayerNode *player);
FOUNDATION_EXPORT BOOL RemoteBuddyTryResetAudioPlayerNode(AVAudioPlayerNode *player);
FOUNDATION_EXPORT BOOL RemoteBuddyTryScheduleAudioPlayerBuffer(
    AVAudioPlayerNode *player, AVAudioPCMBuffer *buffer, AVAudioPlayerNodeCompletionHandler completion);

FOUNDATION_EXPORT AudioUnit _Nullable RemoteBuddyAudioEngineOutputUnit(AVAudioEngine *engine);
FOUNDATION_EXPORT BOOL RemoteBuddyTryAttachAudioPlayer(AVAudioEngine *engine, AVAudioPlayerNode *player);
FOUNDATION_EXPORT BOOL RemoteBuddyTryConnectAudioPlayer(
    AVAudioEngine *engine, AVAudioPlayerNode *player, AVAudioFormat *format);
FOUNDATION_EXPORT BOOL RemoteBuddyTryPrepareAudioEngine(AVAudioEngine *engine);
FOUNDATION_EXPORT BOOL RemoteBuddyTryStartAudioEngine(
    AVAudioEngine *engine, NSError * _Nullable * _Nullable error);
FOUNDATION_EXPORT BOOL RemoteBuddyTryStopAudioEngine(AVAudioEngine *engine);
FOUNDATION_EXPORT AVAudioPCMBuffer * _Nullable RemoteBuddyCreatePCMBuffer(
    AVAudioFormat *format, AVAudioFrameCount capacity);
FOUNDATION_EXPORT OSStatus RemoteBuddySelectAudioUnitDevice(AudioUnit unit, AudioDeviceID device);
FOUNDATION_EXPORT BOOL RemoteBuddyReadAudioUnitDevice(AudioUnit _Nullable unit, AudioDeviceID * _Nullable device);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
