#import "PMSongSearchIndex.h"

#include <algorithm>
#include <string>
#include <vector>

namespace {
using Text = std::u16string;
constexpr NSUInteger kLimit = 200;

struct Entry {
    NSDictionary *song;
    Text title, artist, songID;
};

// Character.isWhitespace || Character.isSpaceChar, including U+001C..001F.
NSCharacterSet *spaces() {
    static NSCharacterSet *set = [NSCharacterSet characterSetWithCharactersInString:
        @"\t\n\v\f\r\034\035\036\037 \u00A0\u1680\u2000\u2001\u2002\u2003\u2004"
         "\u2005\u2006\u2007\u2008\u2009\u200A\u2028\u2029\u202F\u205F\u3000"];
    return set;
}

bool isLatin(UTF32Char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= 0xC0 && c <= 0x24F) || (c >= 0x1E00 && c <= 0x1EFF);
}

Text normalize(NSString *value) {
    if (![value isKindOfClass:NSString.class] || !value.length) return {};
    NSString *s = value.precomposedStringWithCompatibilityMapping.lowercaseString
                       .decomposedStringWithCanonicalMapping;
    static NSCharacterSet *marks = NSCharacterSet.nonBaseCharacterSet;
    static NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    static NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    static NSCharacterSet *symbols = NSCharacterSet.symbolCharacterSet;
    Text result;
    const NSUInteger length = s.length;
    result.reserve(length);
    bool latin = false;
    for (NSUInteger i = 0; i < length;) {
        unichar first = [s characterAtIndex:i++];
        UTF32Char c = first;
        if (CFStringIsSurrogateHighCharacter(first) && i < length) {
            unichar next = [s characterAtIndex:i];
            if (CFStringIsSurrogateLowCharacter(next)) {
                c = CFStringGetLongCharacterForSurrogatePair(first, next);
                ++i;
            }
        }
        if ([marks longCharacterIsMember:c]) {
            if (latin) continue;
        } else {
            latin = isLatin(c);
            if (c == 0xDF) {
                result += u"ss";
                continue;
            }
            if (c == 0x3C2) c = 0x3C3;
            if (![letters longCharacterIsMember:c] && ![digits longCharacterIsMember:c] &&
                ![symbols longCharacterIsMember:c]) continue;
        }
        if (c > 0xFFFF) {
            result.push_back(first);
            result.push_back([s characterAtIndex:i - 1]);
        } else {
            result.push_back(static_cast<char16_t>(c));
        }
    }
    return result;
}

std::vector<Text> queryTerms(NSString *query) {
    std::vector<Text> terms;
    NSString *s = query.precomposedStringWithCompatibilityMapping;
    for (NSString *part in [s componentsSeparatedByCharactersInSet:spaces()]) {
        Text term = normalize(part);
        if (!term.empty() && std::find(terms.begin(), terms.end(), term) == terms.end())
            terms.push_back(std::move(term));
    }
    return terms;
}

// Literal UTF-16 matching mirrors Java String, including partial combining sequences.
int matchRank(const Entry &e, const Text &query, const std::vector<Text> &terms) {
    bool allInTitle = true;
    for (const Text &term : terms) {
        if (e.title.find(term) != Text::npos) continue;
        allInTitle = false;
        if (e.artist.find(term) == Text::npos && e.songID.find(term) == Text::npos) return -1;
    }
    if (e.title == query) return 0;
    const auto titlePos = e.title.find(query);
    if (titlePos == 0) return 10;
    if (titlePos != Text::npos) return 20;
    if (allInTitle) return 30;
    if (e.songID == query) return 40;
    if (e.artist == query) return 50;
    const auto idPos = e.songID.find(query);
    if (idPos == 0) return 60;
    const auto artistPos = e.artist.find(query);
    if (artistPos == 0) return 70;
    if (idPos != Text::npos) return 80;
    if (artistPos != Text::npos) return 90;
    return 100;
}
} // namespace

@implementation PMSongSearchIndex {
    std::vector<Entry> _entries;
}

- (instancetype)initWithSongs:(NSArray<NSDictionary *> *)songs {
    self = [super init];
    if (self) {
        _entries.reserve(songs.count);
        for (NSDictionary *song in songs) {
            if (![song isKindOfClass:NSDictionary.class]) continue;
            _entries.push_back({song, normalize(song[@"title"]), normalize(song[@"artist"]),
                                normalize(song[@"id"])});
        }
    }
    return self;
}

- (NSArray<NSDictionary *> *)search:(NSString *)query total:(NSUInteger *)total {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:spaces()];
    NSMutableArray<NSDictionary *> *result = [NSMutableArray arrayWithCapacity:kLimit];
    if (!trimmed.length) {
        if (total) *total = _entries.size();
        for (const Entry &entry : _entries) {
            if (result.count == kLimit) break;
            [result addObject:entry.song];
        }
        return [result copy];
    }

    const Text key = normalize(trimmed);
    const auto terms = queryTerms(trimmed);
    if (key.empty() || terms.empty()) {
        if (total) *total = 0;
        return @[];
    }

    // Each bucket preserves source order. No rank can contribute more than kLimit songs.
    std::vector<const Entry *> buckets[11];
    NSUInteger count = 0;
    for (const Entry &entry : _entries) {
        int rank = matchRank(entry, key, terms);
        if (rank < 0) continue;
        ++count;
        auto &bucket = buckets[rank / 10];
        if (bucket.size() < kLimit) bucket.push_back(&entry);
    }
    if (total) *total = count;
    for (const auto &bucket : buckets) {
        for (const Entry *entry : bucket) {
            [result addObject:entry->song];
            if (result.count == kLimit) return [result copy];
        }
    }
    return [result copy];
}

@end
