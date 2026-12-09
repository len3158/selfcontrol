//
//  SCDNSServer.m
//  selfcontrold
//

#import "SCDNSServer.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <unistd.h>

static const NSTimeInterval kUpstreamTimeout = 2.5;   // seconds per upstream server
static const uint32_t kBlockedTTL = 60;               // seconds
static const size_t kMaxUDPMessage = 4096;

#pragma mark - DNS wire format helpers

// Parses the single question of a query. Writes the dotted, lowercased name into `name`
// (NUL-terminated) and returns the offset just past the question, or 0 if malformed.
static size_t SCParseQuestion(const uint8_t* msg, size_t len, char name[256], size_t* nameLen,
                              uint16_t* qtype, uint16_t* qclass) {
    if (len < 12) return 0;
    uint16_t flags = (uint16_t)((msg[2] << 8) | msg[3]);
    uint16_t qdcount = (uint16_t)((msg[4] << 8) | msg[5]);
    if ((flags & 0x8000) != 0) return 0;          // it's a response, not a query
    if (((flags >> 11) & 0xF) != 0) return 0;     // opcode other than QUERY
    if (qdcount != 1) return 0;

    size_t p = 12, n = 0;
    while (p < len) {
        uint8_t l = msg[p++];
        if (l == 0) break;
        if ((l & 0xC0) != 0) return 0;            // compression pointer in a question: refuse
        if (p + l > len || n + l + 1 > 255) return 0;
        if (n > 0) name[n++] = '.';
        for (uint8_t i = 0; i < l; i++) {
            char c = (char)msg[p + i];
            if (c >= 'A' && c <= 'Z') c = (char)(c + 32);
            name[n++] = c;
        }
        p += l;
    }
    if (p + 4 > len) return 0;
    *qtype = (uint16_t)((msg[p] << 8) | msg[p + 1]);
    *qclass = (uint16_t)((msg[p + 2] << 8) | msg[p + 3]);
    name[n] = '\0';
    *nameLen = n;
    return p + 4;
}

static void SCPut16(NSMutableData* d, uint16_t v) { uint8_t b[2] = { (uint8_t)(v >> 8), (uint8_t)v }; [d appendBytes: b length: 2]; }
static void SCPut32(NSMutableData* d, uint32_t v) { uint8_t b[4] = { (uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v }; [d appendBytes: b length: 4]; }

@implementation SCDNSServer {
    int _udpSocket;
    int _tcpSocket;
    dispatch_source_t _udpSource;
    dispatch_source_t _tcpSource;
    dispatch_queue_t _queue;          // serial: socket events
    dispatch_queue_t _workQueue;      // concurrent: forwarding
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _udpSocket = -1;
    _tcpSocket = -1;
    _blockedDomains = [SCDomainSet emptySet];
    _allowedDomains = [SCDomainSet emptySet];
    _forcedDomains = [SCDomainSet emptySet];
    _upstreamServers = @[];
    _queue = dispatch_queue_create("selfcontrol.dns.listen", DISPATCH_QUEUE_SERIAL);
    _workQueue = dispatch_queue_create("selfcontrol.dns.forward", DISPATCH_QUEUE_CONCURRENT);
    return self;
}

- (void)dealloc {
    [self stop];
}

#pragma mark - Blocking decision

- (nullable NSData*)blockedResponseForQuery:(NSData*)query {
    const uint8_t* msg = query.bytes;
    char name[256];
    size_t nameLen = 0;
    uint16_t qtype = 0, qclass = 0;
    size_t qEnd = SCParseQuestion(msg, query.length, name, &nameLen, &qtype, &qclass);
    if (qEnd == 0 || nameLen == 0) return nil;

    if (![self.forcedDomains matchesHostnameBytes: name length: nameLen]) {
        if (![self.blockedDomains matchesHostnameBytes: name length: nameLen]) return nil;
        if ([self.allowedDomains matchesHostnameBytes: name length: nameLen]) return nil;
    }

    BOOL isA = (qtype == 1), isAAAA = (qtype == 28);
    NSMutableData* r = [NSMutableData dataWithCapacity: qEnd + 32];
    [r appendBytes: msg length: 2];                                   // ID
    uint16_t rd = (uint16_t)(((msg[2] << 8) | msg[3]) & 0x0100);
    SCPut16(r, (uint16_t)(0x8000 | rd | 0x0080));                     // QR, RD copied, RA, NOERROR
    SCPut16(r, 1);                                                    // QDCOUNT
    SCPut16(r, (isA || isAAAA) && qclass == 1 ? 1 : 0);               // ANCOUNT
    SCPut16(r, 0);                                                    // NSCOUNT
    SCPut16(r, 0);                                                    // ARCOUNT (drops EDNS)
    [r appendBytes: msg + 12 length: qEnd - 12];                      // question
    if ((isA || isAAAA) && qclass == 1) {
        SCPut16(r, 0xC00C);                                           // name: pointer to the question
        SCPut16(r, qtype);
        SCPut16(r, 1);                                                // class IN
        SCPut32(r, kBlockedTTL);
        SCPut16(r, isA ? 4 : 16);
        [r increaseLengthBy: isA ? 4 : 16];                           // 0.0.0.0 / ::
    }
    return r;
}

#pragma mark - Lifecycle

- (BOOL)startOnPort:(uint16_t)port error:(NSError**)error {
    if (self.running) return YES;

    struct sockaddr_in addr = {0};
    addr.sin_len = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int yes = 1;

    _udpSocket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    _tcpSocket = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (_udpSocket < 0 || _tcpSocket < 0) return [self failWithErrno: error during: @"socket"];
    setsockopt(_udpSocket, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    setsockopt(_tcpSocket, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    if (bind(_udpSocket, (struct sockaddr*)&addr, sizeof(addr)) != 0) return [self failWithErrno: error during: @"bind UDP"];
    if (bind(_tcpSocket, (struct sockaddr*)&addr, sizeof(addr)) != 0) return [self failWithErrno: error during: @"bind TCP"];
    if (listen(_tcpSocket, 64) != 0) return [self failWithErrno: error during: @"listen"];
    fcntl(_udpSocket, F_SETFL, O_NONBLOCK);
    fcntl(_tcpSocket, F_SETFL, O_NONBLOCK);

    __weak typeof(self) weakSelf = self;
    int udp = _udpSocket, tcp = _tcpSocket;
    _udpSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)udp, 0, _queue);
    dispatch_source_set_event_handler(_udpSource, ^{ [weakSelf readUDP]; });
    // a socket may only be closed once its dispatch source is fully cancelled
    dispatch_source_set_cancel_handler(_udpSource, ^{ close(udp); });
    _tcpSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)tcp, 0, _queue);
    dispatch_source_set_event_handler(_tcpSource, ^{ [weakSelf acceptTCP]; });
    dispatch_source_set_cancel_handler(_tcpSource, ^{ close(tcp); });
    dispatch_resume(_udpSource);
    dispatch_resume(_tcpSource);

    _running = YES;
    NSLog(@"DNS filter listening on 127.0.0.1:%u", port);
    return YES;
}

- (BOOL)failWithErrno:(NSError**)error during:(NSString*)step {
    int e = errno;
    NSLog(@"ERROR: DNS filter %@ failed: %s", step, strerror(e));
    if (error) *error = [NSError errorWithDomain: NSPOSIXErrorDomain code: e userInfo: @{NSLocalizedDescriptionKey: [NSString stringWithFormat: @"DNS filter %@ failed: %s", step, strerror(e)]}];
    [self stop];
    return NO;
}

- (void)stop {
    // with a dispatch source, its cancel handler closes the socket; without one (start
    // failed before the sources were created), close it here
    if (_udpSource) { dispatch_source_cancel(_udpSource); _udpSource = nil; }
    else if (_udpSocket >= 0) close(_udpSocket);
    if (_tcpSource) { dispatch_source_cancel(_tcpSource); _tcpSource = nil; }
    else if (_tcpSocket >= 0) close(_tcpSocket);
    _udpSocket = -1;
    _tcpSocket = -1;
    _running = NO;
}

#pragma mark - UDP

- (void)readUDP {
    uint8_t buf[kMaxUDPMessage];
    struct sockaddr_storage from;
    socklen_t fromLen = sizeof(from);
    int sock = _udpSocket;
    if (sock < 0) return;
    ssize_t n = recvfrom(sock, buf, sizeof(buf), 0, (struct sockaddr*)&from, &fromLen);
    if (n <= 0) return;

    NSData* query = [NSData dataWithBytes: buf length: (size_t)n];
    NSData* blocked = [self blockedResponseForQuery: query];
    if (blocked != nil) {
        sendto(sock, blocked.bytes, blocked.length, 0, (struct sockaddr*)&from, fromLen);
        return;
    }
    NSData* fromAddr = [NSData dataWithBytes: &from length: fromLen];
    dispatch_async(_workQueue, ^{
        NSData* reply = [self forwardUDP: query];
        if (reply != nil && self.running) {
            sendto(sock, reply.bytes, reply.length, 0, (const struct sockaddr*)fromAddr.bytes, (socklen_t)fromAddr.length);
        }
    });
}

// Fills `addr` for an upstream IPv4/IPv6 string on port 53. Returns the address length or 0.
static socklen_t SCUpstreamAddress(NSString* server, struct sockaddr_storage* addr) {
    memset(addr, 0, sizeof(*addr));
    struct sockaddr_in* a4 = (struct sockaddr_in*)addr;
    struct sockaddr_in6* a6 = (struct sockaddr_in6*)addr;
    if (inet_pton(AF_INET, server.UTF8String, &a4->sin_addr) == 1) {
        a4->sin_len = sizeof(*a4); a4->sin_family = AF_INET; a4->sin_port = htons(53);
        return sizeof(*a4);
    }
    if (inet_pton(AF_INET6, server.UTF8String, &a6->sin6_addr) == 1) {
        a6->sin6_len = sizeof(*a6); a6->sin6_family = AF_INET6; a6->sin6_port = htons(53);
        return sizeof(*a6);
    }
    return 0;
}

static void SCSetTimeouts(int sock, NSTimeInterval seconds) {
    struct timeval tv = { (time_t)seconds, (suseconds_t)((seconds - (time_t)seconds) * 1e6) };
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

- (nullable NSData*)forwardUDP:(NSData*)query {
    for (NSString* server in self.upstreamServers) {
        struct sockaddr_storage addr;
        socklen_t addrLen = SCUpstreamAddress(server, &addr);
        if (addrLen == 0) continue;
        int s = socket(addr.ss_family, SOCK_DGRAM, IPPROTO_UDP);
        if (s < 0) continue;
        SCSetTimeouts(s, kUpstreamTimeout);
        NSData* reply = nil;
        if (connect(s, (struct sockaddr*)&addr, addrLen) == 0 && send(s, query.bytes, query.length, 0) == (ssize_t)query.length) {
            uint8_t buf[kMaxUDPMessage];
            ssize_t n = recv(s, buf, sizeof(buf), 0);
            // the reply must carry the query's ID
            if (n >= 12 && buf[0] == ((const uint8_t*)query.bytes)[0] && buf[1] == ((const uint8_t*)query.bytes)[1]) {
                reply = [NSData dataWithBytes: buf length: (size_t)n];
            }
        }
        close(s);
        if (reply != nil) return reply;
    }
    return nil;
}

#pragma mark - TCP

static BOOL SCReadFully(int s, uint8_t* buf, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t n = recv(s, buf + got, len - got, 0);
        if (n <= 0) return NO;
        got += (size_t)n;
    }
    return YES;
}

static BOOL SCWriteFully(int s, const uint8_t* buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(s, buf + sent, len - sent, 0);
        if (n <= 0) return NO;
        sent += (size_t)n;
    }
    return YES;
}

static NSData* SCReadTCPMessage(int s) {
    uint8_t lenBuf[2];
    if (!SCReadFully(s, lenBuf, 2)) return nil;
    size_t len = (size_t)((lenBuf[0] << 8) | lenBuf[1]);
    if (len < 12) return nil;
    NSMutableData* msg = [NSMutableData dataWithLength: len];
    if (!SCReadFully(s, msg.mutableBytes, len)) return nil;
    return msg;
}

static BOOL SCWriteTCPMessage(int s, NSData* msg) {
    if (msg.length > 0xFFFF) return NO;
    uint8_t lenBuf[2] = { (uint8_t)(msg.length >> 8), (uint8_t)msg.length };
    return SCWriteFully(s, lenBuf, 2) && SCWriteFully(s, msg.bytes, msg.length);
}

- (void)acceptTCP {
    if (_tcpSocket < 0) return;
    int client = accept(_tcpSocket, NULL, NULL);
    if (client < 0) return;
    int flags = fcntl(client, F_GETFL);
    fcntl(client, F_SETFL, flags & ~O_NONBLOCK);
    SCSetTimeouts(client, 5.0);
    int nosig = 1;
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &nosig, sizeof(nosig));

    dispatch_async(_workQueue, ^{
        NSData* query;
        // a client may send several queries on one connection
        while ((query = SCReadTCPMessage(client)) != nil) {
            NSData* reply = [self blockedResponseForQuery: query] ?: [self forwardTCP: query];
            if (reply == nil || !SCWriteTCPMessage(client, reply)) break;
        }
        close(client);
    });
}

- (nullable NSData*)forwardTCP:(NSData*)query {
    for (NSString* server in self.upstreamServers) {
        struct sockaddr_storage addr;
        socklen_t addrLen = SCUpstreamAddress(server, &addr);
        if (addrLen == 0) continue;
        int s = socket(addr.ss_family, SOCK_STREAM, IPPROTO_TCP);
        if (s < 0) continue;
        SCSetTimeouts(s, kUpstreamTimeout);
        int nosig = 1;
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &nosig, sizeof(nosig));
        NSData* reply = nil;
        if (connect(s, (struct sockaddr*)&addr, addrLen) == 0 && SCWriteTCPMessage(s, query)) {
            reply = SCReadTCPMessage(s);
        }
        close(s);
        if (reply != nil) return reply;
    }
    return nil;
}

@end
