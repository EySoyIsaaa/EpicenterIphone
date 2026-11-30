#pragma once
#include <string>
#include <vector>
#include <cstdint>

namespace fusion {
struct Word { long ms; std::string text; };
struct Line { long ms; std::string text; std::vector<Word> words; long end = -1; };
struct Lyrics {
    std::vector<Line> lines;
    std::string mode = "static";
    std::string json() const;
    int active(long positionMs, long offsetMs = 0) const;
};
Lyrics parse(const std::string& source);
std::string embedded(const std::vector<uint8_t>& header);
}
