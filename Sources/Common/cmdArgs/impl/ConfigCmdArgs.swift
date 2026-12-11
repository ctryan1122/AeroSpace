public struct ConfigCmdArgs: CmdArgs, Equatable {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let parser: CmdParser<Self> = .init(
        kind: .config,
        help: config_help_generated,
        flags: [
            "--json": trueBoolFlag(\.json),
            "--keys": trueBoolFlag(\.keys),
            "--major-keys": trueBoolFlag(\.majorKeys),
            "--all-keys": trueBoolFlag(\.allKeys),
            "--config-path": trueBoolFlag(\.configPath),
            "--get": singleValueSubArgParser(\.keyNameToGet, "<name>", Result.success),
            "--persist": trueBoolFlag(\.persist),
        ],
        posArgs: [
            newOptionalPosArgParser(\.action, parseConfigActionArg),
            newOptionalPosArgParser(\.keyNameToSet, consumeStrCliArg),
            newOptionalPosArgParser(\.valueToSet, consumeStrCliArg),
        ],
    )

    public var json: Bool = false
    public var majorKeys: Bool = false
    public var keys: Bool = false
    public var allKeys: Bool = false
    public var configPath: Bool = false
    public var keyNameToGet: String? = nil
    public var action: ConfigAction? = nil
    public var keyNameToSet: String? = nil
    public var valueToSet: String? = nil
    public var persist: Bool = false
}

public enum ConfigAction: String, CaseIterable, Equatable, Sendable {
    case set
    case toggle
}

extension ConfigCmdArgs {
    public enum Mode {
        case getKey(key: String)
        case setKey(key: String, value: String, persist: Bool)
        case toggleKey(key: String, persist: Bool)
        case majorKeys, allKeys, configPath
    }

    public var mode: Mode {
        if let keyNameToGet { return .getKey(key: keyNameToGet) }
        if let action, let keyNameToSet {
            return switch action {
                case .set: .setKey(key: keyNameToSet, value: valueToSet.orDie(), persist: persist)
                case .toggle: .toggleKey(key: keyNameToSet, persist: persist)
            }
        }
        if majorKeys { return .majorKeys }
        if allKeys { return .allKeys }
        if configPath { return .configPath }
        die("At least one mode must be specified")
    }
}

private func parseConfigActionArg(_ input: PosArgParserInput) -> ParsedCliArgs<ConfigAction> {
    .init(parseEnum(input.arg, ConfigAction.self), advanceBy: 1)
}

func parseConfigCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ConfigCmdArgs> {
    parseSpecificCmdArgs(ConfigCmdArgs(commonState: .init(args)), args)
        .flatMap { raw in
            var conflicting: Set<String> = []
            if raw.keyNameToGet != nil { conflicting.insert("--get") }
            if raw.majorKeys { conflicting.insert("--major-keys") }
            if raw.allKeys { conflicting.insert("--all-keys") }
            if raw.configPath { conflicting.insert("--config-path") }
            if let action = raw.action { conflicting.insert(action.rawValue) }
            return switch conflicting.count {
                case 1: .cmd(raw)
                case 0: .failure("Mandatory argument is not specified (set|toggle) or flag (--get|--major-keys|--all-keys|--config-path)")
                default: .failure("Conflicting arguments are specified: \(conflicting.sorted().joined(separator: ", "))")
            }
        }
        .filter("'set' requires <value> argument") { $0.action != .set || $0.valueToSet != nil }
        .filter("'toggle' doesn't accept <value> argument") { $0.action != .toggle || $0.valueToSet == nil }
        .filter("<name> argument is required for set and toggle") { $0.action == nil || $0.keyNameToSet != nil }
        .filter("--persist flag requires set or toggle") { !$0.persist || $0.action != nil }
        .filter("--keys flag requires --get flag") { !$0.keys || $0.keyNameToGet != nil }
        .filter("--json flag requires --get flag") { !$0.json || $0.keyNameToGet != nil }
}
