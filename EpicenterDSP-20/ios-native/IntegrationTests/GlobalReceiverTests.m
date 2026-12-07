#import <XCTest/XCTest.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>
#import "../Global/Shared/LocalLink.h"

@interface GlobalReceiverTests : XCTestCase
@end

@implementation GlobalReceiverTests
- (void)setUp {
    // Unsigned simulator builds have no shared keychain group: use a fixed link key.
    uint8_t key[32];
    for (int i = 0; i < 32; ++i) key[i] = (uint8_t)(i * 7 + 3);
    MDPLinkUseKeyForTesting([NSData dataWithBytes:key length:sizeof(key)]);
}

- (void)tearDown {
    MDPLinkUseKeyForTesting(nil);
}

- (int)connectRawClient {
    const int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in address = {0};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_port = htons(MDP_LINK_PORT);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    XCTAssertEqual(connect(fd, (struct sockaddr *)&address, sizeof(address)), 0);
    struct timeval timeout = { .tv_sec = 2 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    return fd;
}

- (void)testUnauthenticatedPeerIsRejectedAndCannotInjectAudio {
    MDPLinkReceiver *rx = MDPLinkReceiver.shared;
    XCTAssertTrue([rx start]);
    @try {
        [rx setRouteAdmission:YES];
        const int fd = [self connectRawClient];
        uint8_t challenge[24];
        XCTAssertEqual(recv(fd, challenge, sizeof(challenge), MSG_WAITALL), (ssize_t)sizeof(challenge));
        uint8_t forged[48] = {0}; // a client nonce and a proof made without the key
        XCTAssertEqual(send(fd, forged, sizeof(forged), 0), (ssize_t)sizeof(forged));
        [self waitUntil:^BOOL{ return rx.authFailures == 1; }];
        uint8_t byte;
        XCTAssertEqual(recv(fd, &byte, 1, 0), 0); // closed without a server proof
        close(fd);
        XCTAssertFalse(rx.hasPeer);
        XCTAssertEqual(rx.receivedFrames, 0u);
        XCTAssertEqual(rx.peerConnections, 0u);
    } @finally {
        [rx stop];
    }
}

- (void)testSilentPeerTimesOutAndFreesTheLink {
    MDPLinkReceiver *rx = MDPLinkReceiver.shared;
    MDPLinkSender *tx = MDPLinkSender.shared;
    XCTAssertTrue([rx start]);
    const int squatter = [self connectRawClient];
    @try {
        [self waitUntil:^BOOL{ return rx.authFailures == 1; }]; // never answers the challenge
        [tx start];
        [self waitUntil:^BOOL{ return tx.connected && rx.hasPeer; }];
        XCTAssertEqual(tx.authFailures, 0u);
    } @finally {
        close(squatter);
        [tx stop];
        [rx stop];
    }
}
- (void)waitUntil:(BOOL (^)(void))condition {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) [NSThread sleepForTimeInterval:0.005];
    XCTAssertTrue(condition());
}

- (void)testPacketsMeteredWhileBlockedAndNoOldSignalAfterReopening {
    MDPLinkReceiver *rx = MDPLinkReceiver.shared;
    MDPLinkSender *tx = MDPLinkSender.shared;
    XCTAssertTrue([rx start]);
    @try {
        [tx start];
        [self waitUntil:^BOOL{ return tx.connected && rx.hasPeer; }];
        float block[2048], output[2048];
        for (int i = 0; i < 2048; ++i) block[i] = -0.5f;
        [tx pushInterleaved:block frames:1024 channels:2];
        [self waitUntil:^BOOL{ return rx.receivedFrames == 1024; }];
        XCTAssertEqualWithAccuracy(rx.packetRMS, 0.5, 0.00001);
        XCTAssertEqualWithAccuracy(rx.packetPeak, 0.5, 0.00001);
        XCTAssertEqual(rx.nonzeroPackets, 1u);
        XCTAssertEqual(rx.routeDiscardedFrames, 1024u);
        XCTAssertEqual(rx.bufferedFrames, 0u);
        [rx setRouteAdmission:YES];
        [tx pushInterleaved:block frames:1024 channels:2];
        [self waitUntil:^BOOL{ return rx.bufferedFrames == 1024; }];
        [rx setRouteAdmission:NO]; // No render callback while the route is lost.
        XCTAssertEqual(rx.bufferedFrames, 0u);
        [rx setRouteAdmission:YES];
        for (int i = 0; i < 2048; ++i) block[i] = 0.125f;
        [tx pushInterleaved:block frames:1024 channels:2];
        [self waitUntil:^BOOL{ return rx.receivedFrames == 3072; }];
        XCTAssertEqual([rx readInterleaved:output frames:1024], 1024u);
        for (int i = 0; i < 2048; ++i) XCTAssertEqual(output[i], 0.125f);
        XCTAssertEqual(rx.routeDiscardedFrames, 2048u);
        XCTAssertEqual(rx.overruns, 0u);
    } @finally {
        [tx stop];
        [rx stop];
    }
}
@end
