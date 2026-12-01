#import <AVFAudio/AVFAudio.h>
NS_ASSUME_NONNULL_BEGIN
#ifdef __cplusplus
extern "C" {
#endif
BOOL AudioFixtureCatchesCppException(void);
BOOL AudioFixtureCatchesObjectiveCException(void);
AVAudioEngine *AudioFixtureFailingStartEngine(void);
#ifdef __cplusplus
}
#endif
NS_ASSUME_NONNULL_END
