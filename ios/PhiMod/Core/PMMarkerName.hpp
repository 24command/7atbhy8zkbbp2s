#pragma once
#include <string>
namespace pmnoise {
inline int markerKind(std::string name) {
    name.erase(0, name.find_last_of("/\\") + 1);
    for (char &c : name)
        if (c >= 'A' && c <= 'Z')
            c += 'a' - 'A';
    return name == "issubtract0.png" ? 0 : name == "issubtract1.png" ? 1 : -1;
}
} // namespace pmnoise
