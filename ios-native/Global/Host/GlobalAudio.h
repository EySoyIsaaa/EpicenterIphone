#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface GlobalAudio : NSObject
@property(nonatomic, readonly) AVAudioSourceNode *source;
@property(nonatomic) BOOL permitsOutput;
@property(nonatomic, readonly) uint64_t renderedFrames;
- (void)configureEnabled:(BOOL)enabled headphones:(BOOL)headphones intensity:(float)intensity
                   sweep:(float)sweep width:(float)width balance:(float)balance volume:(float)volume
    NS_SWIFT_NAME(configure(enabled:headphones:intensity:sweep:width:balance:volume:));
- (NSDictionary<NSString *, id> *)measurements;
@end
NS_ASSUME_NONNULL_END
