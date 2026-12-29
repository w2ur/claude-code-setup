/// The places the camp can stand. Each is a folder of `scene/landscapes`, and one page of the app.
public enum Landscape: String, CaseIterable, Codable, Sendable {
    case bardenas, namibie

    /// Nothing chosen yet, or a name from another version: the first one.
    public init(saved: String?) { self = saved.flatMap(Landscape.init) ?? .bardenas }

    public var name: String {
        switch self {
        case .bardenas: "Bardenas"
        case .namibie: "Namibie"
        }
    }

    public var page: String { rawValue + ".html" }
}
