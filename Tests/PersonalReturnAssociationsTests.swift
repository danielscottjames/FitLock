import Foundation

// Foundation stand-ins let the production seeding logic run on macOS without
// FamilyControls. The device build separately type-checks Apple's token type.
struct AppReturnMapping: Codable {
    struct Token: Codable, Equatable { var data: Data }
    var token: Token
    var destination: ReturnDestination
}

struct FitLockState {
    var appReturnMappings: [AppReturnMapping]?
    var personalReturnAssociationsVersion: Int?
}

@main
struct PersonalReturnAssociationsTests {
    static func main() throws {
        var state = FitLockState()
        try PersonalReturnAssociations.seed(&state)
        precondition(state.appReturnMappings == nil, "A clean build has no bundled app tokens")

        let destinations: [ReturnDestination] = [.instagram, .reddit, .x, .youtube]
        let data = try JSONEncoder().encode(destinations.enumerated().map { index, destination in
            AppReturnMapping(token: .init(data: Data([UInt8(index)])), destination: destination)
        })
        try PersonalReturnAssociations.seed(&state, from: data)
        let mappings = state.appReturnMappings!
        precondition(mappings.map(\.destination) == [.instagram, .reddit, .x, .youtube])
        precondition(Set(mappings.map { $0.token.data }).count == 4)
        precondition(mappings.allSatisfy { !$0.token.data.isEmpty })
        precondition(state.personalReturnAssociationsVersion == 1)

        try PersonalReturnAssociations.seed(&state, from: data)
        precondition(state.appReturnMappings!.count == 4)

        state.appReturnMappings = []
        try PersonalReturnAssociations.seed(&state, from: data)
        precondition(state.appReturnMappings!.isEmpty, "Manual removal must survive reloading")

        var existing = FitLockState(appReturnMappings: [
            AppReturnMapping(token: mappings[0].token, destination: .facebook)
        ])
        try PersonalReturnAssociations.seed(&existing, from: data)
        precondition(existing.appReturnMappings!.count == 4)
        precondition(existing.appReturnMappings!.first!.destination == .facebook,
                     "A saved user choice must beat the bundled default")
        print("9 personal-association checks passed")
    }
}
