#pragma once
#include <set>
#include <vector>

namespace pmtrash {
// Rows are snapshots. Tokens identify entries across table reloads and store calls.
template<class Text> struct Entry { Text token, title; bool restorable; };

template<class Rows, class Tokens>
void toggleAll(const Rows& rows, Tokens& selected) {
    // Refresh keeps selection a subset of the displayed, uniquely keyed rows.
    if (selected.size() == rows.size()) {
        selected.clear();
        return;
    }
    for (const auto& row : rows) selected.insert(row.token);
}

template<class Rows, class Tokens>
Rows selectedEntries(const Rows& rows, const Tokens& selected, bool restore) {
    Rows batch;
    for (const auto& row : rows)
        if (selected.count(row.token) && (!restore || row.restorable)) batch.push_back(row);
    return batch;
}

template<class Rows, class Tokens>
void refreshSelection(const Rows& rows, Tokens& selected, const Tokens& completed) {
    Tokens remaining;
    for (const auto& row : rows)
        if (selected.count(row.token) && !completed.count(row.token)) remaining.insert(row.token);
    selected.swap(remaining);
}

template<class Tokens, class Rows, class Restore, class Delete>
Tokens apply(const Rows& batch, bool restoring, Restore restore, Delete remove) {
    Tokens completed;
    for (const auto& row : batch)
        if (restoring ? restore(row) : remove(row)) completed.insert(row.token);
    return completed;
}
} // namespace pmtrash
