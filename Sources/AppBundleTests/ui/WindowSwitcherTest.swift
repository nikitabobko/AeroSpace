@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowSwitcherTest {
    init() { setUpWorkspacesForTests() }

    @Test func testAeroRectToAppKitFlip() {
        let rect = Rect(topLeftX: 100, topLeftY: 40, width: 300, height: 28)
        let nsRect = aeroRectToAppKit(rect, mainMonitorHeight: 1440)
        assertEquals(nsRect.origin.x, 100)
        assertEquals(nsRect.origin.y, 1440 - 40 - 28)
        assertEquals(nsRect.size.width, 300)
        assertEquals(nsRect.size.height, 28)
    }

    @Test func testWindowSwitcherSearchAndHotkeyAssignment() {
        let ws1 = Workspace.get(byName: "1")
        let ws2 = Workspace.get(byName: "2")

        var created: [TestWindow] = []
        for idx in 1 ... 11 {
            let parent = idx <= 6 ? ws1.rootTilingContainer : ws2.rootTilingContainer
            created.append(TestWindow.new(id: OpaqueWindowId(UInt64(idx)), parent: parent))
        }
        assertTrue(created[9].focusWindow())

        let titles: [OpaqueWindowId: String] = [
            1: "Notes — Résumé Draft",
            10: "Team Chat | Release Planning",
        ]
        let items = buildWindowSwitcherItems(
            workspaces: [ws2, ws1],
            focusedWindow: created[9],
            focusedWorkspace: ws2,
            titles: titles,
        )

        assertEquals(items.count, 11)
        // First 9 get 1..9 (for Cmd+1..9), items 10+ have nil
        assertEquals(items.compactMap(\.hotkey), Array("123456789"))
        assertNil(items[9].hotkey)
        assertNil(items[10].hotkey)

        let groups = groupWindowSwitcherItems(items)
        assertEquals(groups.map(\.workspaceName), ["1", "2"])
        assertEquals(groups[0].items.count, 6)
        assertEquals(groups[1].items.count, 5)

        // Case-insensitive + diacritic-insensitive + multi-token search renumbers 1..9
        let filteredChat = filterWindowSwitcherItems(items, query: "planning 2")
        assertEquals(filteredChat.count, 1)
        assertEquals(filteredChat[0].windowId, 10)
        assertEquals(filteredChat[0].hotkey, Character("1"))
        assertEquals(resolveWindowSwitcherKey("1", in: filteredChat)?.windowId, 10)

        let filteredAccent = filterWindowSwitcherItems(items, query: "resume")
        assertEquals(filteredAccent.count, 1)
        assertEquals(filteredAccent[0].windowId, 1)

        assertEquals(filterWindowSwitcherItems(items, query: "does-not-exist"), [])
    }

    @Test func testWindowSwitcherCommandParsing() {
        assertNil(parseCommand("window-switcher").errorOrNil)
        testParseSingleCommandSucc("window-switcher", WindowSwitcherCmdArgs(rawArgs: []))
    }
}
