@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FindTabBarTest {
    @Test func testFindsTabGroupWithAtLeastTwoTabs() throws {
        let twoTabs = window(
            subrole: kAXStandardWindowSubrole,
            children: [
                element(role: kAXButtonRole, tabs: nil),
                element(role: kAXTabGroupRole, tabs: nil),
                element(role: kAXTabGroupRole, tabs: 2),
            ],
        )
        #expect(try tabCount(twoTabs) == .res(2))

        let threeTabs = window(
            subrole: kAXStandardWindowSubrole,
            children: [
                element(role: kAXTabGroupRole, tabs: 1),
                element(role: kAXTabGroupRole, tabs: 3),
            ],
        )
        #expect(try tabCount(threeTabs) == .res(3))
    }

    @Test func testIgnoresSingleTabGroup() throws {
        let oneTab = window(subrole: kAXStandardWindowSubrole, children: [element(role: kAXTabGroupRole, tabs: 1)])
        #expect(try tabCount(oneTab) == .res(nil))
    }

    @Test func testIgnoresNonStandardWindow() throws {
        let dialog = window(subrole: kAXDialogSubrole, children: [element(role: kAXTabGroupRole, tabs: 2)])
        #expect(try tabCount(dialog) == .res(nil))
    }

    private func window(subrole: String, children: [Json]) -> [String: Json] {
        [kAXSubroleAttribute: .string(subrole), kAXChildrenAttribute: .array(children)]
    }

    private func element(role: String, tabs: Int?) -> Json {
        var dict: [String: Json] = [kAXRoleAttribute: .string(role)]
        if let tabs { dict[kAXTabsAttribute] = .array((0 ..< tabs).map { _ in .dict([:]) }) }
        return .dict(dict)
    }

    private func tabCount(_ window: [String: Json]) throws -> ResOrTimeout<Int?> {
        try findTabBar(of: window, RunLoopJob(.cancellable)).map { $0?.1 }
    }
}
