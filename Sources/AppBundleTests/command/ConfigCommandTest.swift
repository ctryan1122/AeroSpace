@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ConfigCommandTest {
    init() {
        setUpWorkspacesForTests()
        config = defaultConfig
    }

    @Test func testParse() {
        assertNil(parseCommand("config --major-keys").errorOrNil)
        assertNil(parseCommand("config --all-keys").errorOrNil)
        assertNil(parseCommand("config --config-path").errorOrNil)
        assertNil(parseCommand("config --get foo").errorOrNil)
        assertNil(parseCommand("config --get foo --keys").errorOrNil)
        assertNil(parseCommand("config --get foo --json").errorOrNil)
        assertNil(parseCommand("config --get foo --keys --json").errorOrNil)
        assertNil(parseCommand("config set accordion-padding 10").errorOrNil)
        assertNil(parseCommand("config set accordion-padding +10").errorOrNil)
        assertNil(parseCommand("config set accordion-padding -10").errorOrNil)
        assertNil(parseCommand("config set gaps.inner.horizontal 10 --persist").errorOrNil)
        assertNil(parseCommand("config set default-root-container-layout accordion").errorOrNil)
        assertNil(parseCommand("config toggle focus-follows-mouse.enabled").errorOrNil)
        assertNil(parseCommand("config toggle focus-follows-mouse.enabled --persist").errorOrNil)

        assertEquals(
            parseCommand("config").errorOrNil,
            "Mandatory argument is not specified (set|toggle) or flag (--get|--major-keys|--all-keys|--config-path)",
        )
        // --keys/--json alone still trigger the mandatory-flag check first because they don't
        // contribute to the mandatory-flag set.
        assertEquals(
            parseCommand("config --keys").errorOrNil,
            "Mandatory argument is not specified (set|toggle) or flag (--get|--major-keys|--all-keys|--config-path)",
        )
        assertEquals(
            parseCommand("config --json").errorOrNil,
            "Mandatory argument is not specified (set|toggle) or flag (--get|--major-keys|--all-keys|--config-path)",
        )
        assertEquals(parseCommand("config --major-keys --keys").errorOrNil, "--keys flag requires --get flag")
        assertEquals(parseCommand("config --major-keys --json").errorOrNil, "--json flag requires --get flag")
        assertEquals(parseCommand("config set accordion-padding").errorOrNil, "'set' requires <value> argument")
        assertEquals(parseCommand("config toggle accordion-padding 10").errorOrNil, "'toggle' doesn't accept <value> argument")
        assertEquals(parseCommand("config set").errorOrNil, "'set' requires <value> argument")
        assertEquals(parseCommand("config toggle").errorOrNil, "<name> argument is required for set and toggle")
        assertEquals(
            parseCommand("config --persist").errorOrNil,
            "Mandatory argument is not specified (set|toggle) or flag (--get|--major-keys|--all-keys|--config-path)",
        )

        // Two mandatory flags are mutually exclusive. The collection of conflicting flag names
        // comes from a Set so we can't rely on the order, only the message shape.
        let conflictErr = parseCommand("config --major-keys --all-keys").errorOrNil
        assertTrue(conflictErr?.hasPrefix("Conflicting arguments are specified:") == true)
        assertTrue(conflictErr?.contains("--major-keys") == true)
        assertTrue(conflictErr?.contains("--all-keys") == true)

        let setGetConflict = parseCommand("config set accordion-padding 10 --get foo").errorOrNil
        assertTrue(setGetConflict?.hasPrefix("Conflicting arguments are specified:") == true)
        assertTrue(setGetConflict?.contains("set") == true)
        assertTrue(setGetConflict?.contains("--get") == true)
    }

    @Test func testConfigPath() async {
        let result = await parseCommand("config --config-path").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [configUrl.absoluteURL.path])
    }

    @Test func testMajorKeys() async {
        config.modes = [
            "main": Mode(bindings: [:]),
            "service": Mode(bindings: [:]),
        ]
        let result = await parseCommand("config --major-keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        // The whole listing comes back as one stdout entry separated by newlines.
        // Dict iteration order isn't stable, so sort before asserting.
        let lines = (result.stdout.singleOrNil() ?? "").split(separator: "\n").map(String.init).sorted()
        assertEquals(lines, [
            ".",
            "accordion-padding",
            "automatically-unhide-macos-hidden-apps",
            "default-root-container-layout",
            "default-root-container-orientation",
            "enable-normalization-flatten-containers",
            "enable-normalization-opposite-orientation-for-nested-containers",
            "focus-follows-mouse",
            "gaps",
            "mode",
            "mode.main.binding",
            "mode.service.binding",
            "persistent-workspaces",
        ])
    }

    @Test func testAllKeys() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --all-keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        let lines = Set((result.stdout.singleOrNil() ?? "").split(separator: "\n").map(String.init))
        assertTrue(lines.isSuperset(of: [
            ".",
            "mode",
            "mode.main",
            "mode.main.binding",
            "mode.main.binding.alt-h",
            "accordion-padding",
            "gaps",
            "gaps.inner.horizontal",
            "focus-follows-mouse.enabled",
        ]))
    }

    @Test func testGetRoot_complexObject_fails() async {
        let result = await parseCommand("config --get .").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(
            result.stderr,
            ["Complicated objects can be printed only with --json flag. Alternatively, you can try to inspect keys of the object with --keys flag"],
        )
    }

    @Test func testGetRoot_keys() async {
        config.modes = ["main": Mode(bindings: [:])]
        let result = await parseCommand("config --get . --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        let actual = (result.stdout.singleOrNil() ?? "").split(separator: "\n").map(String.init).sorted()
        assertEquals(actual, [
            "accordion-padding",
            "automatically-unhide-macos-hidden-apps",
            "default-root-container-layout",
            "default-root-container-orientation",
            "enable-normalization-flatten-containers",
            "enable-normalization-opposite-orientation-for-nested-containers",
            "focus-follows-mouse",
            "gaps",
            "mode",
            "persistent-workspaces",
        ])
    }

    @Test func testGetRoot_json() async {
        config.modes = ["main": Mode(bindings: [:])]

        let result = await parseCommand("config --get . --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        let json = result.stdout.singleOrNil().orDie()
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        assertEquals(object?["accordion-padding"] as? Int, defaultConfig.accordionPadding)
        assertEquals(object?["default-root-container-layout"] as? String, defaultConfig.defaultRootContainerLayout.rawValue)
        let gaps = object?["gaps"] as? [String: Any]
        let inner = gaps?["inner"] as? [String: Any]
        assertEquals(inner?["horizontal"] as? Int, defaultConfig.gaps.inner.horizontal.fallbackValue)
        assertEquals(object?["mode"] != nil, true)
    }

    @Test func testGetRoot_keysJson() async {
        config.modes = ["main": Mode(bindings: [:])]

        let result = await parseCommand("config --get . --keys --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        let json = result.stdout.singleOrNil().orDie()
        let keys = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String]
        assertEquals(keys.map(Set.init), Set([
            "accordion-padding",
            "automatically-unhide-macos-hidden-apps",
            "default-root-container-layout",
            "default-root-container-orientation",
            "enable-normalization-flatten-containers",
            "enable-normalization-opposite-orientation-for-nested-containers",
            "focus-follows-mouse",
            "gaps",
            "mode",
            "persistent-workspaces",
        ]))
    }

    @Test func testGetMode_keys_sortedOutput() async {
        config.modes = [
            "main": Mode(bindings: [:]),
            "service": Mode(bindings: [:]),
        ]
        let result = await parseCommand("config --get mode --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        // Plain (non-json) array output is sorted before printing.
        assertEquals(result.stdout, ["main\nservice"])
    }

    @Test func testGetScalar() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [command.shellOfCommandsDescription])
    }

    @Test func testGetScalar_keys_fails() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        // The error message interpolates the enum directly, yielding the default Swift case repr.
        assertEquals(result.stderr, ["--keys flag cannot be applied to scalar object 'string(\"\(command.shellOfCommandsDescription)\")'"])
    }

    @Test func testGetScalar_dereference_fails() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h.foo").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Can't dereference scalar value '\(command.shellOfCommandsDescription)'"])
    }

    @Test func testGetMissingKey_fails() async {
        let result = await parseCommand("config --get nonExistent").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["No value at key token 'nonExistent'"])
    }

    @Test func testGetInvalidPath_emptyKey() async {
        let result = await parseCommand("config --get ''").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid empty key"])
    }

    @Test func testGetInvalidPath_doubleDot() async {
        let result = await parseCommand("config --get a..b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid key 'a..b'"])
    }

    @Test func testGetInvalidPath_trailingDot() async {
        let result = await parseCommand("config --get a.").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid key 'a.'"])
    }

    // The naturally-built configMap (buildConfigMap) never produces arrays, so the array branches
    // of ConfigMapValue.find/dumpAllKeysRecursive are exercised directly here.
    @Test func testFindArrayIndex_success() {
        let arr: ConfigMapValue = .array([.scalar(.string("a")), .scalar(.string("b"))])
        switch arr.find(keyPath: ["1"].slice) {
            case .success(.scalar(.string(let s))): assertEquals(s, "b")
            default: Issue.record(Comment(rawValue: "expected .scalar(.string(\"b\"))"))
        }
    }

    @Test func testFindArrayIndex_outOfBounds() {
        let arr: ConfigMapValue = .array([.scalar(.string("a"))])
        assertFail(arr.find(keyPath: ["5"].slice), "Index out of bounds. Index: 5, Size: 1")
    }

    @Test func testFindArrayIndex_notInt() {
        let arr: ConfigMapValue = .array([.scalar(.string("a"))])
        assertFail(arr.find(keyPath: ["foo"].slice), "Can't convert key token 'foo' to Int")
    }

    @Test func testDumpAllKeys_array() {
        let value: ConfigMapValue = .array([.scalar(.string("a")), .map(["k": .scalar(.int(1))])])
        var result: [String] = []
        value.dumpAllKeysRecursive(path: ".", result: &result)
        assertEquals(result, [".", "0", "1", "1.k"])
    }

    @Test func testSetInt_absolute() async {
        let result = await parseCommand("config set accordion-padding 40").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, ["40"])
        assertEquals(config.accordionPadding, 40)
    }

    @Test func testSetInt_relative() async {
        config.gaps.inner.horizontal = .constant(10)
        var result = await parseCommand("config set gaps.inner.horizontal +5").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["15"])
        assertEquals(config.gaps.inner.horizontal.fallbackValue, 15)

        result = await parseCommand("config set gaps.inner.horizontal -20").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["0"]) // clamped to the minimum
        assertEquals(config.gaps.inner.horizontal.fallbackValue, 0)
    }

    @Test func testSetInt_invalid() async {
        let result = await parseCommand("config set accordion-padding abc").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Expected an integer. Got: 'abc'"])
    }

    @Test func testToggleBool() async {
        config.automaticallyUnhideMacosHiddenApps = false
        let result = await parseCommand("config toggle automatically-unhide-macos-hidden-apps").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, ["true"])
        assertEquals(config.automaticallyUnhideMacosHiddenApps, true)
    }

    @Test func testSetBool_absolute() async {
        let result = await parseCommand("config set automatically-unhide-macos-hidden-apps false").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["false"])
        assertEquals(config.automaticallyUnhideMacosHiddenApps, false)
    }

    @Test func testToggleInt_fails() async {
        let result = await parseCommand("config toggle accordion-padding").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertTrue(result.stderr.singleOrNil()?.contains("Can't toggle an integer setting") == true)
    }

    @Test func testSetEnum() async {
        let result = await parseCommand("config set default-root-container-layout accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["accordion"])
        assertEquals(config.defaultRootContainerLayout, .accordion)
    }

    @Test func testSetEnum_invalid() async {
        let result = await parseCommand("config set default-root-container-layout triangles").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertTrue(result.stderr.singleOrNil()?.contains("Expected one of: tiles, accordion") == true)
    }

    @Test func testSetUnknownKey() async {
        let result = await parseCommand("config set unknown-key 10").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertTrue(result.stderr.singleOrNil()?.hasPrefix("Unknown runtime config key 'unknown-key'") == true)
    }

    @Test func testSetPersistentWorkspaces() async {
        let result = await parseCommand("config set persistent-workspaces A,B,C").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["A, B, C"])
        assertEquals(Array(config.persistentWorkspaces), ["A", "B", "C"])
    }

    @Test func testGetRuntimeKey() async {
        config.accordionPadding = 17
        let result = await parseCommand("config --get accordion-padding").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, ["17"])
    }

    @Test func testSetPersist_writesConfigFile() async {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "aerospace-config-command-test-\(UUID().uuidString).toml")
        let savedConfigUrl = configUrl
        configUrl = url
        defer {
            configUrl = savedConfigUrl
            try? FileManager.default.removeItem(at: url)
        }
        try! "accordion-padding = 30 # my comment\n".write(to: url, atomically: true, encoding: .utf8)

        let result = await parseCommand("config set accordion-padding 40 --persist").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["40"])
        assertEquals(config.accordionPadding, 40)
        assertEquals(try? String(contentsOf: url, encoding: .utf8), "accordion-padding = 40 # my comment\n")
    }
}
