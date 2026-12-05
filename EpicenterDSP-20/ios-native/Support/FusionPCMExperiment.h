#if DEBUG || EPICENTER_LAB
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface FusionPCMExperiment : NSObject
@property(nonatomic, class, readonly) BOOL mixedTapAvailable;
- (void)configureEnabled:(BOOL)enabled intensity:(float)intensity NS_SWIFT_NAME(configure(enabled:intensity:));
- (BOOL)startEngineWithBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error NS_SWIFT_NAME(startEngine(buffer:));
- (BOOL)attachToItem:(AVPlayerItem *)item track:(nullable AVAssetTrack *)track error:(NSError **)error NS_SWIFT_NAME(attach(item:track:));
- (NSDictionary<NSString *, id> *)measurements;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
#endif
