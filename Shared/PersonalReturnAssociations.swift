import Foundation

/// Optional local defaults, matched only by exact opaque token equality.
/// A changed token falls back to the chooser; never infer identity from ordering.
enum PersonalReturnAssociations {
    private static let localURL = Bundle.main.url(forResource: "LocalReturnAssociations", withExtension: "json")

    static func seed(_ state: inout FitLockState) throws {
        guard state.personalReturnAssociationsVersion != 1, let localURL else { return }
        try seed(&state, from: Data(contentsOf: localURL))
    }

    static func seed(_ state: inout FitLockState, from data: Data) throws {
        guard state.personalReturnAssociationsVersion != 1 else { return }
        let defaults = try JSONDecoder().decode([AppReturnMapping].self, from: data)
        var mappings = state.appReturnMappings ?? []
        for mapping in defaults where !mappings.contains(where: { $0.token == mapping.token }) {
            mappings.append(mapping)
        }
        state.appReturnMappings = mappings
        // Seed once, preserving both existing choices and later manual removals.
        state.personalReturnAssociationsVersion = 1
    }
}
