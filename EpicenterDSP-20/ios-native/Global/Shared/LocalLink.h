// Adapted from ios27-media-device-passthrough by nemut.ai (MIT-0). See LICENSE-MIT-0.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#define MDP_LINK_PORT 47219
#define MDP_LINK_HOST "127.0.0.1"

@interface MDPLinkSender : NSObject
@property (class, readonly) MDPLinkSender *shared;
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, readonly) uint64_t sentFrames;
- (void)start;
- (void)stop;
- (void)pushInterleaved:(const float *)samples frames:(uint32_t)frames channels:(uint32_t)channels;
@end

@interface MDPLinkReceiver : NSObject
@property (class, readonly) MDPLinkReceiver *shared;
@property (nonatomic, readonly) BOOL listening;
@property (nonatomic, readonly) int lastListenErrno;
@property (nonatomic, readonly) uint64_t lastPacketMilliseconds;
@property (nonatomic, readonly) BOOL hasPeer;
@property (nonatomic, readonly) uint64_t receivedFrames;
@property (nonatomic, readonly) uint64_t receivedBuffers;
@property (nonatomic, readonly) uint64_t overruns;
@property (nonatomic, readonly) uint64_t underruns;
@property (nonatomic, readonly) uint64_t protocolErrors;
@property (nonatomic, readonly) uint64_t invalidSamples;
@property (nonatomic, readonly) uint32_t bufferedFrames;
@property (nonatomic, readonly) uint64_t routeDiscardedFrames;
@property (nonatomic, readonly) uint64_t nonzeroPackets;
@property (nonatomic, readonly) float packetRMS;
@property (nonatomic, readonly) float packetPeak;
- (void)setRouteAdmission:(BOOL)allowed;

@property (class, nonatomic, readonly) uint32_t targetFrames;
- (BOOL)start;
- (void)stop;
- (uint32_t)readInterleaved:(float *)out frames:(uint32_t)frames;
@end

NS_ASSUME_NONNULL_END
