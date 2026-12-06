// Run with a C++17 host compiler. No UIKit or filesystem store is needed.
#include "../PhiMod/Sources/PMTrashUIBulk.hpp"
#undef NDEBUG
#include <cassert>
#include <string>

using Row = pmtrash::Entry<std::string>;
using Rows = std::vector<Row>;
using Tokens = std::set<std::string>;
using Calls = std::vector<std::string>;

int main() {
    Rows rows{{"a", "same title", true}, {"legacy", "old", false},
              {"b", "same title", true}, {"c", "same title", true}};
    Tokens selected{"a"};
    auto single = pmtrash::selectedEntries(rows, selected, true);
    assert(single.size() == 1 && single.front().token == "a");
    const Tokens all{"a", "b", "c", "legacy"};
    pmtrash::toggleAll(rows, selected);
    assert(selected == all);
    pmtrash::toggleAll(rows, selected);
    assert(selected.empty());
    pmtrash::toggleAll(rows, selected);

    auto restoreBatch = pmtrash::selectedEntries(rows, selected, true);
    // Reorder the live rows and add a new token after confirmation.
    rows = {rows[2], rows[1], {"new", "same title", true}, rows[3], rows[0]};
    Calls restored, deleted;
    auto restore = [&](const Row& r) { restored.push_back(r.token); return r.token != "b"; };
    bool denyLegacy = true;
    auto remove = [&](const Row& r) { deleted.push_back(r.token); return !(denyLegacy && r.token == "legacy"); };
    auto done = pmtrash::apply<Tokens>(restoreBatch, true, restore, remove);
    assert((restored == Calls{"a", "b", "c"}) && deleted.empty());
    assert((done == Tokens{"a", "c"}));
    pmtrash::refreshSelection(rows, selected, done);
    assert((selected == Tokens{"b", "legacy"}));

    rows = {rows[1], rows[2], rows[0]}; // legacy, new (unselected), b
    auto deleteBatch = pmtrash::selectedEntries(rows, selected, false);
    done = pmtrash::apply<Tokens>(deleteBatch, false, restore, remove);
    assert((deleted == Calls{"legacy", "b"}) && restored.size() == 3);
    assert((done == Tokens{"b"}));
    pmtrash::refreshSelection(rows, selected, done);
    assert((selected == Tokens{"legacy"}));

    denyLegacy = false;
    done = pmtrash::apply<Tokens>(pmtrash::selectedEntries(rows, selected, false), false, restore, remove);
    assert((deleted == Calls{"legacy", "b", "legacy"}));
    pmtrash::refreshSelection(rows, selected, done);
    assert(selected.empty());
}
