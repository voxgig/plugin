// What a client shares between threads. Compiled in Swift 6's language mode
// and never run: the check is the compiler's.

import VoxgigPlugin

public let shared = Definition(
    name: "shared",
    define: { inst in inst.export("answer", .num(42)) },
    shape: .map(["retries": .num(3)])
)

public let several: [Definition] = [shared]

public let fault = PluginError("plugin_shared", "shared", ["ref": .str("shared")])

func crosses<T: Sendable>(_ value: T) -> T { return value }

public func sent() -> Int {
    _ = crosses(Value.list([.num(1), .str("a"), .map(["k": .null])]))
    _ = crosses(shared)
    _ = crosses(fault)
    _ = crosses(GraphNode("a", ["b"], [.str("c")]))
    _ = crosses(OrderNode("a", 0, .null))
    _ = crosses(SortKey.list([.num(1), .text("a")]))
    return several.count
}
