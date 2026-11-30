#import <XCTest/XCTest.h>
#import "../Global/Shared/LocalLink.h"

@interface GlobalReceiverTests : XCTestCase
@end

@implementation GlobalReceiverTests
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
