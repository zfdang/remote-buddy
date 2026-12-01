#import <AVFAudio/AVFAudio.h>
NS_ASSUME_NONNULL_BEGIN
#ifdef __cplusplus
extern "C" {
#endif
BOOL AudioFixtureCatchesCppException(void);
BOOL AudioFixtureCatchesObjectiveCException(void);
AVAudioEngine *AudioFixtureFailingStartEngine(void);
AVAudioEngine *AudioFixtureObjectiveCExceptionStartEngine(void);
AVAudioEngine *AudioFixtureCppExceptionStartEngine(void);
BOOL AudioFixtureHandlesNullOutputPointers(void);
#ifdef __cplusplus
}
#endif
NS_ASSUME_NONNULL_END
