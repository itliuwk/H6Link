#pragma once
// H6Link en4 USB transport, scoped to the six H6 CarLife channels.
static const unsigned short TCPPorts[] = {7240, 8240, 9240, 9241, 9242, 9340};
enum { ChannelCount = sizeof(TCPPorts) / sizeof(TCPPorts[0]) };
static const char ServiceName[] = "CarLife-H6Link";
static const char ServiceType[] = "_http._tcp";
static const unsigned char ServiceTXT[] = "\x13" "carlifehost=carlife" "\x0c" "status=ready";

// CarMode on the tested iPhone listens on its own Wi-Fi address.
static NSString *wifiHost(void) {
    struct ifaddrs *interfaces = 0;
    if (getifaddrs(&interfaces)) return 0;
    NSString *host = 0;
    for (struct ifaddrs *item = interfaces; item; item = item->ifa_next) {
        const struct sockaddr *address = item->ifa_addr;
        if (!item->ifa_name || strcmp(item->ifa_name, "en0") || !(item->ifa_flags & IFF_UP) ||
            !address || address->sa_family != AF_INET || address->sa_len < 16) continue;
        const unsigned char *ip = (const unsigned char *)address + 4;
        host = [NSString stringWithFormat:@"%u.%u.%u.%u", ip[0], ip[1], ip[2], ip[3]];
        break;
    }
    freeifaddrs(interfaces);
    return host;
}
typedef struct {
    int listener, client;
    double retryAfter;
} TCPChannel;

static int en4Addresses(struct sockaddr_in6 *linkLocal) {
    struct ifaddrs *interfaces = 0;
    if (getifaddrs(&interfaces) != 0) return -1;
    int addresses = 0;
    for (struct ifaddrs *item = interfaces; item; item = item->ifa_next) {
        if (!item->ifa_name || strcmp(item->ifa_name, "en4") || !item->ifa_addr || !(item->ifa_flags & IFF_UP)) continue;
        if (item->ifa_addr->sa_family == AF_INET) addresses |= 1;
        if (item->ifa_addr->sa_family != AF_INET6 || item->ifa_addr->sa_len < sizeof(*linkLocal)) continue;
        addresses |= 2;
        const struct sockaddr_in6 *address = (const struct sockaddr_in6 *)item->ifa_addr;
        const unsigned char *bytes = address->sin6_addr.s6_addr;
        if (!linkLocal->sin6_scope_id && bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) {
            *linkLocal = *address;
            linkLocal->sin6_scope_id = if_nametoindex("en4");
        }
    }
    freeifaddrs(interfaces);
    return addresses;
}

static int openTCPListener(struct sockaddr_in6 address, unsigned short port, int *failure) {
    int listener = socket(AF_INET6, SOCK_STREAM, 0);
    if (listener < 0) {
        *failure = errno;
        return -1;
    }
    const int reuse = 1;
    address.sin6_port = htons(port);
    if (fcntl(listener, F_SETFL, O_NONBLOCK) < 0 ||
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse)) < 0 ||
        setsockopt(listener, IPPROTO_IPV6, IPV6_BOUND_IF, &address.sin6_scope_id, sizeof(address.sin6_scope_id)) < 0 ||
        bind(listener, (const struct sockaddr *)&address, sizeof(address)) < 0 || listen(listener, 4) < 0) {
        *failure = errno;
        close(listener);
        return -1;
    }
    return listener;
}

