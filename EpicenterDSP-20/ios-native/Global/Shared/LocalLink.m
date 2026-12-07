// Adapted from ios27-media-device-passthrough by nemut.ai (MIT-0). See LICENSE-MIT-0.
#import "LocalLink.h"
#import "GlobalLinkFormat.h"
#import "GlobalLinkRecovery.h"
#import <time.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <fcntl.h>
#import <poll.h>
#import <errno.h>
#import <math.h>
#import <stdbool.h>
#import <string.h>
#import <os/log.h>
#import <stdatomic.h>
#import <os/lock.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonHMAC.h>

static os_log_t MDPLinkLog(void) {
    static os_log_t l;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ l = os_log_create("com.epicenterdsp.player.fusiondev.global", "link"); });
    return l;
}

// ── Authenticated handshake ──────────────────────────────────────────────────────────
// Loopback is shared by every app on the device, so a connection proves knowledge of the
// per-installation key before any PCM is exchanged:
//   host → extension  challenge: magic (8) + server nonce (16)
//   extension → host  response:  client nonce (16) + HMAC(key, "C", server, client) (32)
//   host → extension  proof:     HMAC(key, "S", client, server) (32)
// The extension streams only after verifying the proof (no audio reaches a port squatter);
// the host admits PCM only from a peer whose response verified (no injection), and an
// unauthenticated connection is dropped after the timeout (it cannot hold the link).
#define LINK_HELLO_MAGIC UINT64_C(0x455043484c4f3031)
#define LINK_KEY_BYTES 32
#define LINK_NONCE_BYTES 16
#define LINK_MAC_BYTES CC_SHA256_DIGEST_LENGTH
#define LINK_CHALLENGE_BYTES (sizeof(uint64_t) + LINK_NONCE_BYTES)
#define LINK_RESPONSE_BYTES (LINK_NONCE_BYTES + LINK_MAC_BYTES)
#define LINK_HANDSHAKE_TIMEOUT_NS (1000 * NSEC_PER_MSEC)
#define LINK_RETRY_AFTER_FAILURE_NS (1000 * NSEC_PER_MSEC)

static NSString *const MDPLinkKeyService = @"com.epicenterdsp.global.link";
static NSString *const MDPLinkKeyAccount = @"link-key-v1";
static os_unfair_lock MDPLinkKeyLock = OS_UNFAIR_LOCK_INIT;
static NSData *MDPLinkTestingKey;
static NSData *MDPLinkCachedKey;

void MDPLinkUseKeyForTesting(NSData *key) {
    os_unfair_lock_lock(&MDPLinkKeyLock);
    MDPLinkTestingKey = key.length == LINK_KEY_BYTES ? [key copy] : nil;
    os_unfair_lock_unlock(&MDPLinkKeyLock);
}

static NSData *MDPLinkReadStoredKey(void) {
    // No access group: the query searches every group of the process, and the shared group
    // is the first keychain-access-groups entry of both the host and the extension.
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: MDPLinkKeyService,
        (__bridge id)kSecAttrAccount: MDPLinkKeyAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    const OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecSuccess) {
        NSData *key = CFBridgingRelease(result);
        if ([key isKindOfClass:NSData.class] && key.length == LINK_KEY_BYTES) return key;
        os_log_error(MDPLinkLog(), "link key has an invalid length");
        return nil;
    }
    if (status != errSecItemNotFound) os_log_error(MDPLinkLog(), "link key read failed status=%d", (int)status);
    return nil;
}

static NSData *MDPLinkCreateStoredKey(void) {
    uint8_t bytes[LINK_KEY_BYTES];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return nil;
    NSData *key = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    NSDictionary *item = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: MDPLinkKeyService,
        (__bridge id)kSecAttrAccount: MDPLinkKeyAccount,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        (__bridge id)kSecValueData: key,
    };
    const OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    if (status == errSecSuccess) return key;
    if (status == errSecDuplicateItem) return MDPLinkReadStoredKey(); // the other side won the race
    os_log_error(MDPLinkLog(), "link key store failed status=%d", (int)status);
    return nil;
}

/// Never called on the render thread: only from the link queues.
static NSData *MDPLinkKey(void) {
    os_unfair_lock_lock(&MDPLinkKeyLock);
    NSData *key = MDPLinkTestingKey ?: MDPLinkCachedKey;
    os_unfair_lock_unlock(&MDPLinkKeyLock);
    if (key) return key;
    key = MDPLinkReadStoredKey() ?: MDPLinkCreateStoredKey();
    if (!key) return nil; // e.g. before the first unlock: retried on the next connection
    os_unfair_lock_lock(&MDPLinkKeyLock);
    if (!MDPLinkCachedKey) MDPLinkCachedKey = key;
    key = MDPLinkTestingKey ?: MDPLinkCachedKey;
    os_unfair_lock_unlock(&MDPLinkKeyLock);
    return key;
}

static void MDPLinkMAC(NSData *key, uint8_t role, const uint8_t *first, const uint8_t *second, uint8_t *out) {
    static const char label[] = "EpicenterDSP Global link v1";
    CCHmacContext context;
    CCHmacInit(&context, kCCHmacAlgSHA256, key.bytes, key.length);
    CCHmacUpdate(&context, label, sizeof(label) - 1);
    CCHmacUpdate(&context, &role, 1);
    CCHmacUpdate(&context, first, LINK_NONCE_BYTES);
    CCHmacUpdate(&context, second, LINK_NONCE_BYTES);
    CCHmacFinal(&context, out);
}

static bool MDPLinkEqual(const uint8_t *a, const uint8_t *b, size_t length) {
    uint8_t difference = 0;
    for (size_t i = 0; i < length; i++) difference |= a[i] ^ b[i];
    return difference == 0;
}

static uint64_t MDPLinkNow(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

typedef NS_ENUM(int, MDPLinkAuth) { MDPLinkAwaitChallenge, MDPLinkAwaitProof, MDPLinkReady };

#define MDP_LINK_CHUNK_BYTES (GLOBAL_LINK_HEADER_BYTES + GLOBAL_LINK_MAX_SAMPLES * sizeof(float))

#define SEND_RING_SAMPLES 8192

@implementation MDPLinkSender {
    _Atomic int _fd;
    dispatch_queue_t _q;
    dispatch_source_t _timer;
    float *_ring;
    _Atomic uint64_t _w;
    _Atomic uint64_t _r;
    _Atomic bool _running;
    BOOL _connecting;
    _Atomic uint64_t _sentFrames;
    uint8_t *_txBuf;
    size_t _txLen;
    size_t _txOff;
    uint32_t _txSamples;
    // Handshake state, sender queue only.
    MDPLinkAuth _auth;
    uint8_t _hs[LINK_CHALLENGE_BYTES > LINK_MAC_BYTES ? LINK_CHALLENGE_BYTES : LINK_MAC_BYTES];
    size_t _hsLen;
    uint8_t _serverNonce[LINK_NONCE_BYTES], _clientNonce[LINK_NONCE_BYTES];
    uint64_t _hsDeadline, _retryAfter;
    _Atomic uint64_t _authFailures;
}

+ (MDPLinkSender *)shared {
    static MDPLinkSender *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[MDPLinkSender alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _fd = -1;
        _q = dispatch_queue_create("com.epicenterdsp.player.fusiondev.global.link.send", DISPATCH_QUEUE_SERIAL);
        _ring = calloc(SEND_RING_SAMPLES, sizeof(float));
        _txBuf = calloc(1, MDP_LINK_CHUNK_BYTES);
    }
    return self;
}

- (BOOL)connected { return _fd >= 0 && _auth == MDPLinkReady; }
- (uint64_t)sentFrames { return _sentFrames; }
- (uint64_t)authFailures { return _authFailures; }

/// Sender queue only.
- (void)dropLink:(BOOL)authFailure {
    if (_fd >= 0) { close(_fd); _fd = -1; }
    _connecting = NO;
    _auth = MDPLinkAwaitChallenge;
    _hsLen = 0;
    _txLen = _txOff = 0;
    _txSamples = 0;
    if (authFailure) {
        _authFailures++;
        _retryAfter = MDPLinkNow() + LINK_RETRY_AFTER_FAILURE_NS;
    }
}

- (void)start {
    if (_running) return;
    _r = atomic_load(&_w);
    _txLen = _txOff = 0;
    _txSamples = 0;
    _sentFrames = 0;
    _authFailures = 0;
    _running = YES;
    dispatch_async(_q, ^{ (void)MDPLinkKey(); }); // warm the keychain read before the handshake
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _q);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC, 2 * NSEC_PER_MSEC);
    __weak typeof(self) weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak pump]; });
    dispatch_resume(_timer);
    os_log_error(MDPLinkLog(), "sender started");
}

- (void)stop {
    _running = NO;
    if (_timer) { dispatch_source_cancel(_timer); _timer = nil; }
    dispatch_sync(_q, ^{
        [self dropLink:NO];
        self->_retryAfter = 0;
    });
    os_log(MDPLinkLog(), "sender stopped sent=%llu", (unsigned long long)_sentFrames);
}

- (void)pushInterleaved:(const float *)samples frames:(uint32_t)frames channels:(uint32_t)channels {
    if (!samples || frames == 0 || channels != 2 || !_running) return;
    uint64_t w = atomic_load_explicit(&_w, memory_order_relaxed);
    const uint32_t room = globalLinkFreeSamples(w, atomic_load_explicit(&_r, memory_order_acquire), SEND_RING_SAMPLES);
    frames = MIN(frames, room / GLOBAL_LINK_CHANNELS);
    for (uint32_t i = 0; i < frames; i++) {
        float l = samples[i * channels];
        float r = (channels > 1) ? samples[i * channels + 1] : l;
        _ring[(w + 0) % SEND_RING_SAMPLES] = l;
        _ring[(w + 1) % SEND_RING_SAMPLES] = r;
        w += 2;
    }
    atomic_store_explicit(&_w, w, memory_order_release);
}

- (void)ensureConnected {
    if (_fd < 0) {
        if (MDPLinkNow() < _retryAfter) return;
        const int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) return;
        const int one = 1, socketLimit = 16384;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &socketLimit, sizeof(socketLimit));
        const int flags = fcntl(fd, F_GETFL, 0);
        if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) { close(fd); return; }
        struct sockaddr_in address = {0};
        address.sin_len = sizeof(address);
        address.sin_family = AF_INET;
        address.sin_port = htons(MDP_LINK_PORT);
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        const int result = connect(fd, (struct sockaddr *)&address, sizeof(address));
        if (result != 0 && errno != EINPROGRESS) { close(fd); return; }
        _fd = fd;
        _connecting = result != 0;
        _auth = MDPLinkAwaitChallenge;
        _hsLen = 0;
        _hsDeadline = MDPLinkNow() + LINK_HANDSHAKE_TIMEOUT_NS;
        _r = atomic_load_explicit(&_w, memory_order_acquire);
        _txLen = _txOff = 0;
        _txSamples = 0;
    }
    if (!_connecting) return;
    struct pollfd pending = { .fd = _fd, .events = POLLOUT };
    if (poll(&pending, 1, 0) <= 0) {
        if (MDPLinkNow() > _hsDeadline) [self dropLink:NO];
        return;
    }
    int error = 0;
    socklen_t length = sizeof(error);
    if (getsockopt(_fd, SOL_SOCKET, SO_ERROR, &error, &length) != 0 || error != 0) {
        [self dropLink:NO];
        return;
    }
    _connecting = NO;
}

/// Runs the client side of the handshake; YES once the host proved it holds the key.
- (BOOL)authenticate {
    if (MDPLinkNow() > _hsDeadline) {
        os_log_error(MDPLinkLog(), "handshake timed out");
        [self dropLink:YES];
        return NO;
    }
    const size_t need = _auth == MDPLinkAwaitChallenge ? LINK_CHALLENGE_BYTES : LINK_MAC_BYTES;
    while (_hsLen < need) {
        const ssize_t n = recv(_fd, _hs + _hsLen, need - _hsLen, 0);
        if (n > 0) { _hsLen += (size_t)n; continue; }
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return NO;
        os_log_error(MDPLinkLog(), "handshake closed errno=%d", n < 0 ? errno : 0);
        [self dropLink:YES];
        return NO;
    }
    NSData *key = MDPLinkKey();
    if (!key) {
        os_log_error(MDPLinkLog(), "handshake has no link key");
        [self dropLink:YES];
        return NO;
    }
    if (_auth == MDPLinkAwaitChallenge) {
        uint64_t magic;
        memcpy(&magic, _hs, sizeof(magic));
        if (magic != LINK_HELLO_MAGIC || SecRandomCopyBytes(kSecRandomDefault, LINK_NONCE_BYTES, _clientNonce) != errSecSuccess) {
            os_log_error(MDPLinkLog(), "handshake challenge rejected");
            [self dropLink:YES];
            return NO;
        }
        memcpy(_serverNonce, _hs + sizeof(magic), LINK_NONCE_BYTES);
        uint8_t response[LINK_RESPONSE_BYTES];
        memcpy(response, _clientNonce, LINK_NONCE_BYTES);
        MDPLinkMAC(key, 'C', _serverNonce, _clientNonce, response + LINK_NONCE_BYTES);
        // 48 bytes on a fresh socket fit the send buffer: a short write is a broken peer.
        if (send(_fd, response, sizeof(response), 0) != (ssize_t)sizeof(response)) {
            [self dropLink:YES];
            return NO;
        }
        _auth = MDPLinkAwaitProof;
        _hsLen = 0;
        return NO;
    }
    uint8_t expected[LINK_MAC_BYTES];
    MDPLinkMAC(key, 'S', _clientNonce, _serverNonce, expected);
    if (!MDPLinkEqual(expected, _hs, LINK_MAC_BYTES)) {
        os_log_error(MDPLinkLog(), "handshake proof rejected: the listener does not hold the link key");
        [self dropLink:YES];
        return NO;
    }
    _auth = MDPLinkReady;
    _r = atomic_load_explicit(&_w, memory_order_acquire);
    _txLen = _txOff = 0;
    _txSamples = 0;
    os_log(MDPLinkLog(), "sender authenticated");
    return YES;
}

- (BOOL)flushPending {
    while (_txOff < _txLen) {
        ssize_t sent = send(_fd, _txBuf + _txOff, _txLen - _txOff, 0);
        if (sent > 0) { _txOff += (size_t)sent; continue; }
        if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return NO;
        os_log_error(MDPLinkLog(), "send failed errno=%d", errno);
        [self dropLink:NO];
        return NO;
    }
    if (_txSamples) { _sentFrames += _txSamples / 2; _txSamples = 0; }
    return YES;
}

- (void)pump {
    if (!_running) return;
    [self ensureConnected];
    if (_fd < 0 || _connecting) return;
    if (_auth != MDPLinkReady && ![self authenticate]) return;

    if (![self flushPending]) return;

    uint64_t w = atomic_load_explicit(&_w, memory_order_acquire);
    uint64_t r = _r;
    if (w <= r) return;
    uint64_t avail = w - r;

    while (avail >= 2) {
        uint32_t n = (uint32_t)MIN(avail, (uint64_t)GLOBAL_LINK_MAX_SAMPLES);
        n &= ~1u;
        if (n == 0) break;

        globalLinkWriteHeader(_txBuf, n);
        float *payload = (float *)(void *)(_txBuf + GLOBAL_LINK_HEADER_BYTES);
        for (uint32_t i = 0; i < n; i++) payload[i] = _ring[(r + i) % SEND_RING_SAMPLES];

        _txLen = GLOBAL_LINK_HEADER_BYTES + (size_t)n * sizeof(float);
        _txOff = 0;
        _txSamples = n;

        r += n;
        avail -= n;
        _r = r;

        if (![self flushPending]) return;
    }
    _r = r;
}

@end


#define RECV_RING_SAMPLES 8192
#define RX_BUF_BYTES      65536

@implementation MDPLinkReceiver {
    _Atomic int _listenFd;
    int _lastListenErrno;
    _Atomic uint64_t _lastPacketMilliseconds;
    _Atomic int _peerFd;                     // authenticated peer only
    int _pendingFd;                          // receiver queue only: connection in handshake
    uint8_t _hs[LINK_RESPONSE_BYTES];
    size_t _hsLen;
    uint8_t _serverNonce[LINK_NONCE_BYTES];
    uint64_t _hsDeadline;
    _Atomic uint64_t _authFailures;
    dispatch_queue_t _q;
    dispatch_source_t _timer;
    float *_ring;
    _Atomic uint64_t _w;
    _Atomic uint64_t _r;
    uint8_t *_rxBuf;
    size_t _rxLen;
    _Atomic uint64_t _badSamples;
    _Atomic uint64_t _receivedFrames, _receivedBuffers, _overruns, _underruns, _protocolErrors;
    _Atomic uint64_t _peerEpoch;
    BOOL _routeAdmission; // Only the receiver queue mutates admission and the discard watermark.
    _Atomic uint64_t _discardBefore, _routeDiscardedFrames;
    _Atomic uint64_t _nonzeroPackets;
    _Atomic float _packetRMS, _packetPeak;
    GlobalLinkReader _reader;        // render thread only
    _Atomic bool _softRecovery;
    // Build 26 transport instrumentation (counters only; written by one thread each).
    _Atomic uint64_t _partialUnderruns, _reprimes;
    _Atomic uint32_t _lowWaterFrames;         // render thread; UINT32_MAX = not measured
    uint64_t _lastPacketNanos;                // receiver queue only
    _Atomic uint64_t _maxReceiveGapMicros, _receiveGapsOver20ms, _peerConnections;
}

+ (MDPLinkReceiver *)shared {
    static MDPLinkReceiver *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[MDPLinkReceiver alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _listenFd = -1;
        _peerFd = -1;
        _pendingFd = -1;
        _q = dispatch_queue_create("com.epicenterdsp.player.fusiondev.global.link.recv", DISPATCH_QUEUE_SERIAL);
        _ring = calloc(RECV_RING_SAMPLES, sizeof(float));
        _rxBuf = calloc(1, RX_BUF_BYTES);
        _softRecovery = true;
        _lowWaterFrames = UINT32_MAX;
    }
    return self;
}

- (int)lastListenErrno { return _lastListenErrno; }
- (uint64_t)lastPacketMilliseconds { return _lastPacketMilliseconds; }
- (BOOL)listening { return _listenFd >= 0; }
- (BOOL)hasPeer { return _peerFd >= 0; }
- (uint64_t)receivedFrames { return _receivedFrames; }
- (uint64_t)receivedBuffers { return _receivedBuffers; }
- (uint64_t)underruns { return _underruns; }
- (uint64_t)overruns { return _overruns; }
- (uint64_t)protocolErrors { return _protocolErrors; }
- (uint64_t)invalidSamples { return _badSamples; }

- (uint64_t)nonzeroPackets { return _nonzeroPackets; }
- (float)packetRMS { return _packetRMS; }
- (float)packetPeak { return _packetPeak; }
- (uint64_t)routeDiscardedFrames { return _routeDiscardedFrames; }
- (BOOL)softUnderrunRecovery { return atomic_load_explicit(&_softRecovery, memory_order_relaxed); }
- (void)setSoftUnderrunRecovery:(BOOL)enabled { atomic_store_explicit(&_softRecovery, enabled, memory_order_relaxed); }
- (uint64_t)partialUnderruns { return _partialUnderruns; }
- (uint64_t)reprimes { return _reprimes; }
- (int64_t)lowWaterFrames { const uint32_t v = _lowWaterFrames; return v == UINT32_MAX ? -1 : (int64_t)v; }
- (uint64_t)maxReceiveGapMicroseconds { return _maxReceiveGapMicros; }
- (uint64_t)receiveGapsOver20ms { return _receiveGapsOver20ms; }
- (uint64_t)peerConnections { return _peerConnections; }
- (uint64_t)authFailures { return _authFailures; }

- (void)setRouteAdmission:(BOOL)allowed {
    dispatch_sync(_q, ^{
        if (self->_routeAdmission == allowed) return;
        self->_routeAdmission = allowed;
        if (!allowed) self->_discardBefore = self->_w;
    });
}

+ (uint32_t)targetFrames { return 1024; }

- (uint32_t)bufferedFrames {
    uint64_t w = atomic_load_explicit(&_w, memory_order_acquire);
    uint64_t r = MAX(atomic_load(&_r), atomic_load(&_discardBefore));
    if (w <= r) return 0;
    uint64_t samples = w - r;
    if (samples > RECV_RING_SAMPLES) samples = RECV_RING_SAMPLES;
    return (uint32_t)(samples / 2);
}

- (BOOL)start {
    if (_listenFd >= 0) return YES;
    _lastListenErrno = 0;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        _lastListenErrno = errno;
        os_log_error(MDPLinkLog(), "receiver socket failed errno=%d", errno);
        return NO;
    }
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

    struct sockaddr_in a;
    memset(&a, 0, sizeof(a));
    a.sin_len = sizeof(a);
    a.sin_family = AF_INET;
    a.sin_port = htons(MDP_LINK_PORT);
    inet_pton(AF_INET, MDP_LINK_HOST, &a.sin_addr);

    if (bind(fd, (struct sockaddr *)&a, sizeof(a)) != 0) {
        _lastListenErrno = errno;
        os_log_error(MDPLinkLog(), "bind failed errno=%d", errno);
        close(fd);
        return NO;
    }
    if (listen(fd, 1) != 0) {
        _lastListenErrno = errno;
        os_log_error(MDPLinkLog(), "listen failed errno=%d", errno);
        close(fd);
        return NO;
    }
    int fl = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, fl | O_NONBLOCK);
    _listenFd = fd;
    _rxLen = 0;
    _lastPacketMilliseconds = 0;
    _routeAdmission = NO;
    _discardBefore = _w;
    _nonzeroPackets = 0;
    _packetPeak = _packetRMS = 0;
    _routeDiscardedFrames = 0;
    _receivedFrames = _receivedBuffers = _underruns = _overruns = _protocolErrors = _badSamples = 0;
    _partialUnderruns = _reprimes = _maxReceiveGapMicros = _receiveGapsOver20ms = _peerConnections = 0;
    _authFailures = 0;
    _hsLen = 0;
    _lowWaterFrames = UINT32_MAX;
    _lastPacketNanos = 0;
    os_log_error(MDPLinkLog(), "receiver listening port=%d", MDP_LINK_PORT);
    dispatch_async(_q, ^{ (void)MDPLinkKey(); }); // warm the keychain read before the handshake

    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _q);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC, 1 * NSEC_PER_MSEC);
    __weak typeof(self) weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak pump]; });
    dispatch_resume(_timer);
    return YES;
}

- (void)stop {
    if (_timer) { dispatch_source_cancel(_timer); _timer = nil; }
    dispatch_sync(_q, ^{
        if (self->_peerFd >= 0) { close(self->_peerFd); self->_peerFd = -1; }
        if (self->_pendingFd >= 0) { close(self->_pendingFd); self->_pendingFd = -1; }
        self->_hsLen = 0;
        if (self->_listenFd >= 0) { close(self->_listenFd); self->_listenFd = -1; }
        self->_rxLen = 0;
    });
}

- (void)writeSamples:(const uint8_t *)bytes count:(uint32_t)count {
    uint64_t w = atomic_load_explicit(&_w, memory_order_relaxed);
    _lastPacketMilliseconds = (uint64_t)(NSDate.date.timeIntervalSince1970 * 1000.0);
    // Delivery jitter of the extension → host link (includes the 5 ms pump period).
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (_lastPacketNanos) {
        const uint64_t gap = (now - _lastPacketNanos) / 1000;
        if (gap > _maxReceiveGapMicros) _maxReceiveGapMicros = gap;
        if (gap > 20000) _receiveGapsOver20ms++;
    }
    _lastPacketNanos = now;
    uint32_t accepted = 0;
    if (_routeAdmission) {
        accepted = MIN(count, globalLinkFreeSamples(w, atomic_load_explicit(&_r, memory_order_acquire), RECV_RING_SAMPLES));
        _overruns += (count - accepted) / 2;
    } else {
        _routeDiscardedFrames += count / 2;
    }
    uint64_t badBefore = _badSamples;
    #if DEBUG || EPICENTER_LAB
    double squares = 0;
    float peak = 0;
    #endif
    for (uint32_t i = 0; i < count; i++) {
        float v;
        memcpy(&v, bytes + (size_t)i * sizeof(float), sizeof(v));
        if (!isfinite(v)) { v = 0.0f; _badSamples++; }
        #if DEBUG || EPICENTER_LAB
        squares += (double)v * v;
        peak = fmaxf(peak, fabsf(v));
        #endif
        if (i < accepted) _ring[(w + i) % RECV_RING_SAMPLES] = v;
    }
    #if DEBUG || EPICENTER_LAB
    _packetRMS = (float)sqrt(squares / count);
    _packetPeak = peak;
    if (peak > 0) _nonzeroPackets++;
    #endif
    atomic_store_explicit(&_w, w + accepted, memory_order_release);
    _receivedBuffers++;
    // Publish the completed packet after its measurements and admitted samples.
    _receivedFrames += count / 2;

    if (_badSamples > badBefore) {
        static int logged = 0;
        if (logged++ < 20) {
            os_log_error(MDPLinkLog(), "sanitized=%llu total=%llu",
                         (unsigned long long)(_badSamples - badBefore),
                         (unsigned long long)_badSamples);
        }
    }
}

- (void)consume {
    size_t off = 0;
    size_t skipped = 0;
    while (_rxLen - off >= GLOBAL_LINK_HEADER_BYTES) {
        uint32_t count = 0;
        const enum GlobalLinkRecord frame = globalLinkReadHeader(_rxBuf + off, _rxLen - off, &count);
        if (frame == GlobalLinkIncomplete) break;
        if (frame == GlobalLinkInvalid) {
            off++;
            skipped++;
            continue;
        }
        const size_t need = GLOBAL_LINK_HEADER_BYTES + (size_t)count * sizeof(float);
        [self writeSamples:_rxBuf + off + GLOBAL_LINK_HEADER_BYTES count:count];
        off += need;
    }
    if (off > 0) {
        memmove(_rxBuf, _rxBuf + off, _rxLen - off);
        _rxLen -= off;
    }
    if (skipped > 0) {
        _protocolErrors += skipped;
        static int logged = 0;
        if (logged++ < 20) {
            os_log_error(MDPLinkLog(), "discarded=%zu bad=%llu",
                         skipped, (unsigned long long)_badSamples);
        }
    }
}

- (void)rejectPending:(const char *)reason {
    os_log_error(MDPLinkLog(), "peer rejected: %{public}s", reason);
    if (_pendingFd >= 0) { close(_pendingFd); _pendingFd = -1; }
    _hsLen = 0;
    _authFailures++;
}

/// Accepts one connection at a time and promotes it to the peer only after its proof verifies.
- (void)admitPeer {
    if (_pendingFd < 0) {
        const int c = accept(_listenFd, NULL, NULL);
        if (c < 0) return;
        const int one = 1, socketLimit = 32768;
        setsockopt(c, SOL_SOCKET, SO_RCVBUF, &socketLimit, sizeof(socketLimit));
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        const int fl = fcntl(c, F_GETFL, 0);
        if (fl < 0 || fcntl(c, F_SETFL, fl | O_NONBLOCK) < 0) { close(c); return; }
        uint8_t challenge[LINK_CHALLENGE_BYTES];
        const uint64_t magic = LINK_HELLO_MAGIC;
        if (SecRandomCopyBytes(kSecRandomDefault, LINK_NONCE_BYTES, _serverNonce) != errSecSuccess) { close(c); return; }
        memcpy(challenge, &magic, sizeof(magic));
        memcpy(challenge + sizeof(magic), _serverNonce, LINK_NONCE_BYTES);
        _pendingFd = c;
        _hsLen = 0;
        _hsDeadline = MDPLinkNow() + LINK_HANDSHAKE_TIMEOUT_NS;
        if (send(c, challenge, sizeof(challenge), 0) != (ssize_t)sizeof(challenge)) [self rejectPending:"challenge not sent"];
        return;
    }
    if (MDPLinkNow() > _hsDeadline) { [self rejectPending:"handshake timed out"]; return; }
    while (_hsLen < LINK_RESPONSE_BYTES) {
        // Read exactly the response: PCM sent after the proof stays in the socket for pump.
        const ssize_t n = recv(_pendingFd, _hs + _hsLen, LINK_RESPONSE_BYTES - _hsLen, 0);
        if (n > 0) { _hsLen += (size_t)n; continue; }
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return;
        [self rejectPending:"closed during handshake"];
        return;
    }
    NSData *key = MDPLinkKey();
    if (!key) { [self rejectPending:"no link key"]; return; }
    uint8_t expected[LINK_MAC_BYTES];
    MDPLinkMAC(key, 'C', _serverNonce, _hs, expected);
    if (!MDPLinkEqual(expected, _hs + LINK_NONCE_BYTES, LINK_MAC_BYTES)) { [self rejectPending:"bad proof"]; return; }
    uint8_t proof[LINK_MAC_BYTES];
    MDPLinkMAC(key, 'S', _hs, _serverNonce, proof);
    if (send(_pendingFd, proof, sizeof(proof), 0) != (ssize_t)sizeof(proof)) { [self rejectPending:"proof not sent"]; return; }
    _discardBefore = _w;
    _peerEpoch++;
    _rxLen = 0;
    _lastPacketNanos = 0;
    _peerConnections++;
    _peerFd = _pendingFd;
    _pendingFd = -1;
    _hsLen = 0;
    os_log_error(MDPLinkLog(), "peer authenticated");
}

- (void)pump {
    if (_listenFd < 0) return;
    if (_peerFd < 0) {
        [self admitPeer];
        return;
    }
    for (int pass = 0; pass < 8; pass++) {
        if (_rxLen >= RX_BUF_BYTES) return;
        ssize_t n = recv(_peerFd, _rxBuf + _rxLen, RX_BUF_BYTES - _rxLen, 0);
        if (n == 0) {
            os_log(MDPLinkLog(), "peer disconnected");
            close(_peerFd); _peerFd = -1;
            _rxLen = 0;
            return;
        }
        if (n < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) return;
            os_log_error(MDPLinkLog(), "recv failed errno=%d", errno);
            close(_peerFd); _peerFd = -1;
            _rxLen = 0;
            return;
        }
        _rxLen += (size_t)n;
        [self consume];
    }
}

- (uint32_t)readInterleaved:(float *)out frames:(uint32_t)frames {
    const uint64_t w = atomic_load_explicit(&_w, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&_r, memory_order_relaxed);
    const uint64_t epoch = _peerEpoch;
    const uint64_t previousEpoch = _reader.renderEpoch;
    const GlobalLinkReadResult result = globalLinkRead(&_reader, _ring, RECV_RING_SAMPLES, w, &r,
        atomic_load_explicit(&_discardBefore, memory_order_acquire), epoch, out, frames,
        atomic_load_explicit(&_softRecovery, memory_order_relaxed));
    if (result.discardedFrames) _routeDiscardedFrames += result.discardedFrames;
    if (result.underrun) { _underruns++; if (result.partial) _partialUnderruns++; }
    if (result.reprimed) _reprimes++;
    if (epoch != previousEpoch) _lowWaterFrames = UINT32_MAX;
    if (_reader.primed && result.levelFrames < _lowWaterFrames) _lowWaterFrames = result.levelFrames;
    atomic_store_explicit(&_r, r, memory_order_release);
    return result.frames;
}

@end
