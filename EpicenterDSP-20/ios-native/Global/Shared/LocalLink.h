// Adapted from ios27-media-device-passthrough by nemut.ai (MIT-0). See LICENSE-MIT-0.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#define MDP_LINK_PORT 47219
#define MDP_LINK_HOST "127.0.0.1"

/// Every loopback connection must complete a mutual HMAC-SHA256 challenge before any PCM
/// crosses it, so other apps on the device can neither receive the routed audio, inject
/// samples nor hold the link. The 32-byte key is random per installation and lives in the
/// keychain access group shared by the host app and the extension (see the entitlements).
/// Tests may install a fixed key; pass nil to return to the keychain key.
FOUNDATION_EXPORT void MDPLinkUseKeyForTesting(NSData *_Nullable key);

@interface MDPLinkSender : NSObject
@property (class, readonly) MDPLinkSender *shared;
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, readonly) uint64_t sentFrames;
/// Handshakes the sender abandoned: no key, wrong server proof, timeout or a closed peer.
@property (nonatomic, readonly) uint64_t authFailures;
- (void)start;
- (void)stop;
- (void)pushInterleaved:(const float *)samples frames:(uint32_t)frames channels:(uint32_t)channels;
@end

@interface MDPLinkReceiver : NSObject
@property (class, readonly) MDPLinkReceiver *shared;
@property (nonatomic, readonly) BOOL listening;
@property (nonatomic, readonly) int lastListenErrno;
@property (nonatomic, readonly) uint64_t lastPacketMilliseconds;
/// YES only for a peer that completed the authenticated handshake.
@property (nonatomic, readonly) BOOL hasPeer;
/// Connections rejected before they could deliver PCM (bad proof, timeout, no key).
@property (nonatomic, readonly) uint64_t authFailures;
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
/// Build 26: fade the tail before an underrun gap and the head after the re-prime
/// (GlobalLinkRecovery.h). Default YES; NO reproduces build 25's hard cut / hard re-entry.
@property (atomic) BOOL softUnderrunRecovery;
@property (nonatomic, readonly) uint64_t partialUnderruns;
@property (nonatomic, readonly) uint64_t reprimes;
/// Lowest buffered level seen while primed since the peer connected; -1 = not measured.
@property (nonatomic, readonly) int64_t lowWaterFrames;
@property (nonatomic, readonly) uint64_t maxReceiveGapMicroseconds;
@property (nonatomic, readonly) uint64_t receiveGapsOver20ms;
@property (nonatomic, readonly) uint64_t peerConnections;

@property (class, nonatomic, readonly) uint32_t targetFrames;
- (BOOL)start;
- (void)stop;
- (uint32_t)readInterleaved:(float *)out frames:(uint32_t)frames;
@end

NS_ASSUME_NONNULL_END
