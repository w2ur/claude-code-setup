// The places whose files not every Mac has: whether they are missing because something broke, or because they never were.
import Foundation

public enum Place: String, Codable, Sendable, CaseIterable {
    case limits = "limites", tasks = "taches", portrait, sessions

    /// In `~/.claude`. One of them there, and the place is.
    var files: [String] {
        switch self {
        case .limits: ["state/session-watch/limits.json"]
        case .tasks: ["state/tasks"]
        case .portrait: ["portrait.md", "state/portrait"]
        case .sessions: ["sessions"]
        }
    }
}

enum Presence { case present, absent, unreadable }

func presence(_ place: Place, in config: String, files: any FileAccess) -> Presence {
    var found = Presence.absent
    for f in place.files {
        do { _ = try files.info("\(config)/\(f)"); return .present } catch FileError.missing {
            // A link that leads nowhere was put there: its disk may be unplugged.
            let (folder, name) = (("\(config)/\(f)" as NSString).deletingLastPathComponent, (f as NSString).lastPathComponent)
            if (try? files.list(folder))?.contains(where: { $0.name == name && $0.isLink }) == true { found = .unreadable }
        } catch { found = .unreadable }
    }
    return found
}

/// Only what never was here may be left out: a file that was here and is gone is a failure, and one that cannot be looked at may be there.
func neverSeen(_ presence: Presence, _ wasSeen: Bool) -> Bool { presence == .absent && !wasSeen }

/// The places seen once on this Mac, in the app's preferences. `domain`: another one than the app's, for the tests.
public struct PlaceMemory: Sendable {
    private static let key = "places-vues"
    private let domain: String?
    public init(domain: String? = nil) { self.domain = domain }
    private var store: UserDefaults { domain.flatMap { UserDefaults(suiteName: $0) } ?? .standard }

    var seen: Set<Place> { Set((store.stringArray(forKey: Self.key) ?? []).compactMap(Place.init)) }
    func keep(_ seen: Set<Place>) { store.set(seen.map(\.rawValue).sorted(), forKey: Self.key) }
}
