@testable import AppBundle
import Foundation
import Testing

@Suite struct PersistConfigTest {
    private func change(_ text: String, _ keyPath: String, _ value: RuntimeConfigValue) -> String {
        applyTomlValueChange(text, keyPath: keyPath.split(separator: ".").map(String.init), value: value)
    }

    @Test func testReplaceRootKey_preservesComment() {
        let input = "gaps.outer.top = 26 # menu bar\ngaps.inner.horizontal = 0\n"
        assertEquals(change(input, "gaps.outer.top", .int(10)), "gaps.outer.top = 10 # menu bar\ngaps.inner.horizontal = 0\n")
    }

    @Test func testReplaceKeyInSection() {
        let input = "[gaps]\n    inner.horizontal = 0 # x\n    inner.vertical = 0\n"
        assertEquals(change(input, "gaps.inner.horizontal", .int(12)), "[gaps]\n    inner.horizontal = 12 # x\n    inner.vertical = 0\n")
    }

    @Test func testReplaceKeyInQuotedSection() {
        let input = "[mode.\"main\".binding]\n  alt-h = 'focus left'\n"
        assertEquals(
            change(input, "mode.main.binding.alt-h", .string("focus right")),
            "[mode.\"main\".binding]\n  alt-h = \"focus right\"\n",
        )
    }

    @Test func testReplaceOnlyMatchingSection() {
        let input = "[mode.main.binding]\nalt-h = 'focus left'\n[mode.service.binding]\nalt-h = 'reload-config'\n"
        assertEquals(
            change(input, "mode.service.binding.alt-h", .string("mode main")),
            "[mode.main.binding]\nalt-h = 'focus left'\n[mode.service.binding]\nalt-h = \"mode main\"\n",
        )
    }

    @Test func testInsertIntoExistingSection() {
        let input = "[gaps]\n    inner.horizontal = 5\n[mode.main.binding]\n    alt-h = 'focus left'\n"
        assertEquals(
            change(input, "gaps.inner.vertical", .int(7)),
            "[gaps]\n    inner.horizontal = 5\n    inner.vertical = 7\n[mode.main.binding]\n    alt-h = 'focus left'\n",
        )
    }

    @Test func testCreateNewSection() {
        let input = "accordion-padding = 30\n"
        assertEquals(change(input, "gaps.outer.top", .int(10)), "accordion-padding = 30\n\n[gaps.outer]\ntop = 10\n")
    }

    @Test func testInsertRootKeyBeforeFirstSection() {
        let input = "[mode.main.binding]\nalt-h = 'focus left'\n"
        assertEquals(
            change(input, "accordion-padding", .int(0)),
            "accordion-padding = 0\n[mode.main.binding]\nalt-h = 'focus left'\n",
        )
    }

    @Test func testHashInsideStringIsNotAComment() {
        let input = "title = \"a # b\" # comment\n"
        assertEquals(change(input, "title", .string("c")), "title = \"c\" # comment\n")
    }

    @Test func testAlignmentPaddingIsPreserved() {
        let input = "gaps.outer.top =        26\ngaps.outer.left =\t0\n"
        var result = change(input, "gaps.outer.top", .int(31))
        result = applyTomlValueChange(result, keyPath: ["gaps", "outer", "left"], value: .int(5))
        assertEquals(result, "gaps.outer.top =        31\ngaps.outer.left =\t5\n")
    }

    @Test func testFormatValues() {
        let input = "a = 1\nb = true\nc = \"x\"\nd = [\"A\", \"B\"]\n"
        var result = change(input, "a", .int(2))
        result = applyTomlValueChange(result, keyPath: ["b"], value: .bool(false))
        result = applyTomlValueChange(result, keyPath: ["c"], value: .string("y\"z"))
        result = applyTomlValueChange(result, keyPath: ["d"], value: .stringArray(["C", "D"]))
        assertEquals(result, "a = 2\nb = false\nc = \"y\\\"z\"\nd = [\"C\", \"D\"]\n")
    }

    @Test func testReplaceMultiLineValue() {
        let input = """
            persistent-workspaces = ["A", "B", "C",
                                     "D", "E"]
            accordion-padding = 30
            """
        assertEquals(
            change(input, "persistent-workspaces", .stringArray(["X", "Y"])),
            """
            persistent-workspaces = ["X", "Y"]
            accordion-padding = 30
            """,
        )
    }

    @Test func testReplaceMultiLineValue_preservesComment() {
        let input = "gaps.inner.horizontal = [\n    1,\n] # comment\n"
        assertEquals(change(input, "gaps.inner.horizontal", .int(10)), "gaps.inner.horizontal = 10 # comment\n")
    }

    @Test func testBracketsInsideMultilineCommentAreIgnored() {
        let input = """
            persistent-workspaces = [
                "A", # ] not the end of the array
                "B",
            ]
            accordion-padding = 30
            """
        assertEquals(
            change(input, "persistent-workspaces", .stringArray(["X"])),
            """
            persistent-workspaces = ["X"]
            accordion-padding = 30
            """,
        )
    }

    @Test func testArrayOfTablesIsNotMistakenForASection() {
        let input = "[[on-window-detected]]\nif.app-name-regex-substring = 'X'\nrun = ['layout floating']\n"
        // The key doesn't exist, so a new table is created at the end without touching the array table.
        assertEquals(
            change(input, "gaps.inner.vertical", .int(3)),
            input + "\n[gaps.inner]\nvertical = 3\n",
        )
    }
}
