import Foundation

/// One line on a consent screen: one thing that a connected tool can do, in plain words,
/// with its own on/off switch. `actionIDs` are the app's internal action names.
struct SetupConsentItem: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let title: String
    let detail: String
    let isOnByDefault: Bool
    /// The connection cannot work without the item, so the screen shows it without a switch.
    let isRequired: Bool
    let actionIDs: [String]
}

/// The person's choices on one consent screen.
struct SetupConsent: Hashable, Codable, Sendable {
    let items: [SetupConsentItem]
    private(set) var chosenIDs: Set<String>

    init(items: [SetupConsentItem]) {
        self.items = items
        chosenIDs = Set(items.filter { $0.isOnByDefault || $0.isRequired }.map(\.id))
    }

    func isOn(_ itemID: String) -> Bool { chosenIDs.contains(itemID) }

    mutating func set(_ itemID: String, on: Bool) {
        guard let item = items.first(where: { $0.id == itemID }), !item.isRequired else { return }
        if on { chosenIDs.insert(itemID) } else { chosenIDs.remove(itemID) }
    }

    /// The internal action names that the person allowed, in item order, without repeats.
    var allowedActionIDs: [String] {
        var seen: Set<String> = []
        return items.filter { chosenIDs.contains($0.id) }
            .flatMap(\.actionIDs)
            .filter { seen.insert($0).inserted }
    }
}

/// The words around the check boxes on one consent screen.
struct SetupConsentText: Hashable, Sendable {
    let intro: String
    /// Short lines under the boxes, for example what always asks and what is never allowed.
    let notes: [String]

    static let assistant = SetupConsentText(
        intro: SetupCopy.Assistant.intro,
        notes: [SetupCopy.Assistant.alwaysAsks, SetupCopy.Assistant.never])
}
