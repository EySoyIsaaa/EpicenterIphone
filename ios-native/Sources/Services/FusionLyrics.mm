#import "../../Support/FusionLyrics.h"
#include "../../../fusion/lyrics/Lyrics.hpp"
NSData *FusionParseLyrics(NSString *text) {
    try {
        const char *value = text.UTF8String;
        if (!value) return nil;
        auto json = fusion::parse(value).json();
        return [NSData dataWithBytes:json.data() length:json.size()];
    } catch (...) { return nil; }
}
NSString *FusionReadEmbedded(NSData *data) {
    if (!data.length) return nil;
    try {
        const auto *p = static_cast<const uint8_t *>(data.bytes);
        auto lyrics = fusion::embedded({p, p + data.length});
        return [[NSString alloc] initWithBytes:lyrics.data() length:lyrics.size() encoding:NSUTF8StringEncoding];
    } catch (...) { return nil; }
}
