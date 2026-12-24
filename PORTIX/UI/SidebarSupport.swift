import Foundation

enum SidebarSearch {
    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(query: String, fields: [String]) -> Bool {
        let normalized = normalize(normalizedQuery(query))
        guard !normalized.isEmpty else { return true }

        let terms = normalized.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }

        let searchable = normalize(fields.joined(separator: "\n"))
        return terms.allSatisfy { searchable.contains($0) }
    }

    static func matches(query: String, device: DeviceRecord) -> Bool {
        matches(
            query: query,
            fields: [device.name, device.address, device.notes]
        )
    }

    static func matches(query: String, host: SSHHostRecord) -> Bool {
        matches(
            query: query,
            fields: [
                host.name,
                host.host,
                String(host.port),
                host.username,
                host.notes
            ]
        )
    }

    static func matches(query: String, item: UnifiedSidebarItem) -> Bool {
        switch item {
        case .bluetooth(let device):
            return matches(query: query, device: device)
        case .ssh(let host):
            return matches(query: query, host: host)
        }
    }

    private static func normalize(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
    }
}

enum UnifiedSidebarOrder {
    static func sorted(_ items: [UnifiedSidebarItem]) -> [UnifiedSidebarItem] {
        items.sorted { left, right in
            if left.sortOrder != right.sortOrder {
                return left.sortOrder < right.sortOrder
            }
            let nameOrder = left.name.localizedCaseInsensitiveCompare(right.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return stableKey(left) < stableKey(right)
        }
    }

    static func moving(
        _ item: UnifiedSidebarItem,
        in items: [UnifiedSidebarItem],
        before targetID: UnifiedDeviceSelection?
    ) -> [UnifiedSidebarItem] {
        var ordered = items.filter { $0.id != item.id }
        if let targetID,
           let index = ordered.firstIndex(where: { $0.id == targetID }) {
            ordered.insert(item, at: index)
        } else {
            ordered.append(item)
        }
        return ordered
    }

    private static func stableKey(_ item: UnifiedSidebarItem) -> String {
        switch item {
        case .bluetooth(let device):
            return "0:\(device.address)"
        case .ssh(let host):
            return "1:\(host.id.uuidString)"
        }
    }
}
