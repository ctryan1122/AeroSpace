import Common
import OrderedCollections

/// A value of a config setting that can be changed at runtime via the `config set`/`config toggle` commands.
enum RuntimeConfigValue: Equatable, Sendable {
    case int(Int)
    case bool(Bool)
    case string(String)
    case stringArray([String])

    var describe: String {
        switch self {
            case .int(let value): value.description
            case .bool(let value): value.description
            case .string(let value): value
            case .stringArray(let value): value.joined(separator: ", ")
        }
    }

    var configMapValue: ConfigMapValue {
        switch self {
            case .int(let value): .scalar(.int(value))
            case .bool(let value): .scalar(.bool(value))
            case .string(let value): .scalar(.string(value))
            case .stringArray(let value): .array(value.map { .scalar(.string($0)) })
        }
    }
}

/// How the user asked to change a config setting.
enum RuntimeConfigSetOperation: Equatable, Sendable {
    /// Absolute value from the command line, e.g. `10` or `accordion`.
    case absolute(String)
    /// Increment/decrement for integer settings, e.g. `+5` or `-5`.
    case relative(Int)
    /// Flip a boolean setting.
    case toggle

    static func parse(_ raw: String) -> Self {
        if raw.count > 1 && raw.first == "+", let delta = Int(raw.dropFirst()) {
            return .relative(delta)
        }
        if raw.count > 1 && raw.first == "-", let delta = Int(raw.dropFirst()) {
            return .relative(-delta)
        }
        return .absolute(raw)
    }
}

struct RuntimeConfigKey {
    let get: @MainActor (Config) -> RuntimeConfigValue
    let set: @MainActor (inout Config, RuntimeConfigSetOperation) -> ResOrStr<RuntimeConfigValue>
    let onSet: (@MainActor () -> Void)?

    init(
        get: @escaping @MainActor (Config) -> RuntimeConfigValue,
        set: @escaping @MainActor (inout Config, RuntimeConfigSetOperation) -> ResOrStr<RuntimeConfigValue>,
        onSet: (@MainActor () -> Void)? = nil,
    ) {
        self.get = get
        self.set = set
        self.onSet = onSet
    }
}

@MainActor private func applyIntOperation(
    _ operation: RuntimeConfigSetOperation,
    current: Int,
    min: Int,
) -> ResOrStr<Int> {
    switch operation {
        case .relative(let delta):
            return .success(max(min, current + delta))
        case .toggle:
            return .failure("Can't toggle an integer setting. Use an absolute value or a relative one like '+5' or '-5'")
        case .absolute(let raw):
            guard let value = Int(raw) else {
                return .failure("Expected an integer. Got: \(raw.singleQuoted)")
            }
            guard value >= min else {
                return .failure("The value must be >= \(min). Got: \(value)")
            }
            return .success(value)
    }
}

@MainActor private func intKey(
    _ keyPath: WritableKeyPath<Config, Int>,
    min: Int = 0,
) -> RuntimeConfigKey {
    RuntimeConfigKey(
        get: { .int($0[keyPath: keyPath]) },
        set: { config, operation in
            applyIntOperation(operation, current: config[keyPath: keyPath], min: min).map { value in
                config[keyPath: keyPath] = value
                return .int(value)
            }
        },
    )
}

@MainActor private func boolKey(
    _ keyPath: WritableKeyPath<Config, Bool>,
    onSet: (@MainActor () -> Void)? = nil,
) -> RuntimeConfigKey {
    RuntimeConfigKey(
        get: { .bool($0[keyPath: keyPath]) },
        set: { config, operation in
            let newValue: Bool
            switch operation {
                case .toggle: newValue = !config[keyPath: keyPath]
                case .absolute(let raw):
                    guard let parsed = Bool(raw.lowercased()) else {
                        return .failure("Expected 'true' or 'false'. Got: \(raw.singleQuoted)")
                    }
                    newValue = parsed
                case .relative:
                    return .failure("Can't apply a relative change to a boolean setting. Use 'true', 'false' or 'config toggle'")
            }
            config[keyPath: keyPath] = newValue
            return .success(.bool(newValue))
        },
        onSet: onSet,
    )
}

@MainActor private func layoutKey(_ keyPath: WritableKeyPath<Config, Layout>) -> RuntimeConfigKey {
    RuntimeConfigKey(
        get: { .string($0[keyPath: keyPath].rawValue) },
        set: { config, operation in
            switch operation {
                case .toggle, .relative:
                    return .failure("Expected one of: \(Layout.allCases.map(\.rawValue).joined(separator: ", "))")
                case .absolute(let raw):
                    guard let layout = raw.parseLayout() else {
                        return .failure("Expected one of: \(Layout.allCases.map(\.rawValue).joined(separator: ", ")). Got: \(raw.singleQuoted)")
                    }
                    config[keyPath: keyPath] = layout
                    return .success(.string(layout.rawValue))
            }
        },
    )
}

@MainActor private func orientationKey(_ keyPath: WritableKeyPath<Config, DefaultContainerOrientation>) -> RuntimeConfigKey {
    let allowedValues = DefaultContainerOrientation.allCases.map(\.rawValue)
    return RuntimeConfigKey(
        get: { .string($0[keyPath: keyPath].rawValue) },
        set: { config, operation in
            guard case .absolute(let raw) = operation,
                  let orientation = DefaultContainerOrientation(rawValue: raw.lowercased())
            else {
                return .failure("Expected one of: \(allowedValues.joined(separator: ", "))")
            }
            config[keyPath: keyPath] = orientation
            return .success(.string(orientation.rawValue))
        },
    )
}

@MainActor private func gapKey(_ keyPath: WritableKeyPath<Config, DynamicConfigValue<Int>>) -> RuntimeConfigKey {
    RuntimeConfigKey(
        get: { .int($0[keyPath: keyPath].fallbackValue) },
        set: { config, operation in
            applyIntOperation(operation, current: config[keyPath: keyPath].fallbackValue, min: 0).map { value in
                config[keyPath: keyPath] = .constant(value)
                return .int(value)
            }
        },
    )
}

@MainActor private func persistentWorkspacesKey(_ keyPath: WritableKeyPath<Config, OrderedSet<String>>) -> RuntimeConfigKey {
    RuntimeConfigKey(
        get: { .stringArray(Array($0[keyPath: keyPath])) },
        set: { config, operation in
            guard case .absolute(let raw) = operation else {
                return .failure("Expected a comma-separated list of workspace names")
            }
            let names = raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let set = OrderedSet(names)
            config[keyPath: keyPath] = set
            return .success(.stringArray(Array(set)))
        },
    )
}

extension DynamicConfigValue {
    /// The value that is used when the current monitor doesn't match any per-monitor rule.
    var fallbackValue: Value {
        switch self {
            case .constant(let value): value
            case .perMonitor(_, default: let value): value
        }
    }
}

/// The list of config settings that can be changed at runtime, keyed by their config file key paths.
@MainActor let runtimeConfigKeys: [String: RuntimeConfigKey] = [
    "accordion-padding": intKey(\Config.accordionPadding),
    "enable-normalization-flatten-containers": boolKey(\Config.enableNormalizationFlattenContainers),
    "enable-normalization-opposite-orientation-for-nested-containers": boolKey(\Config.enableNormalizationOppositeOrientationForNestedContainers),
    "default-root-container-layout": layoutKey(\Config.defaultRootContainerLayout),
    "default-root-container-orientation": orientationKey(\Config.defaultRootContainerOrientation),
    "focus-follows-mouse.enabled": boolKey(\Config.focusFollowsMouse.enabled) {
        syncFocusFollowsMouse(config)
    },
    "automatically-unhide-macos-hidden-apps": boolKey(\Config.automaticallyUnhideMacosHiddenApps),
    "persistent-workspaces": persistentWorkspacesKey(\Config.persistentWorkspaces),

    "gaps.inner.horizontal": gapKey(\Config.gaps.inner.horizontal),
    "gaps.inner.vertical": gapKey(\Config.gaps.inner.vertical),
    "gaps.outer.left": gapKey(\Config.gaps.outer.left),
    "gaps.outer.bottom": gapKey(\Config.gaps.outer.bottom),
    "gaps.outer.top": gapKey(\Config.gaps.outer.top),
    "gaps.outer.right": gapKey(\Config.gaps.outer.right),
]

@MainActor func applyRuntimeConfigChange(
    keyPath: String,
    operation: RuntimeConfigSetOperation,
) -> ResOrStr<RuntimeConfigValue> {
    guard let key = runtimeConfigKeys[keyPath] else {
        let available = runtimeConfigKeys.keys.sorted().joined(separator: "\n  ")
        return .failure("Unknown runtime config key \(keyPath.singleQuoted). Available keys:\n  \(available)")
    }
    var newConfig = config
    switch key.set(&newConfig, operation) {
        case .success(let value):
            config = newConfig
            key.onSet?()
            return .success(value)
        case .failure(let error):
            return .failure(error)
    }
}
