// Adapted from ios27-media-device-passthrough by nemut.ai (MIT-0). See LICENSE-MIT-0.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^PassthroughSampleHandler)(const float *_Nonnull *_Nonnull data,
                                      uint32_t channels,
                                      uint32_t frames,
                                      double hostTime);

@interface MDPDriver : NSObject

@property (class, readonly) MDPDriver *shared;

@property (nonatomic) float volume;
@property (nonatomic) BOOL muted;

- (OSStatus)publishWithDeviceUID:(NSString *)deviceUID;
- (void)unpublish;

- (void)startCaptureWithHandler:(PassthroughSampleHandler)handler;
- (void)stopCapture;

@property (nonatomic, readonly) double sampleRate;
@property (nonatomic, readonly) uint32_t channelCount;
@property (nonatomic, readonly) uint64_t framesDelivered;

@end

NS_ASSUME_NONNULL_END
