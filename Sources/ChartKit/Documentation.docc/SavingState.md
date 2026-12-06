# Saving State

Keep a chart as the user left it between launches.

## Overview

A ``ChartSnapshot`` holds a chart's state: its symbol and timeframe, series style, colors, indicators and panes, and the drawings of every symbol. A snapshot is `Codable` and encodes as JSON. It records the engine and engine version that wrote it, and only that engine can restore it.

### Save automatically

Give ``ChartConfiguration/stateStore`` a store and the chart saves itself:

```swift
let configuration = ChartConfiguration(
    initialIndicators: [.volume],
    stateStore: .file(at: .applicationSupportDirectory.appending(path: "Charts/main.json"))
)
```

When it starts, the controller loads the saved snapshot before the chart loads any data, so the first bars the chart asks for are those of the restored market. It then saves a new snapshot shortly after each change the chart reports, whether your code or the user made it. ``ChartController/restoredFromStore`` tells whether the chart started from saved state, and ``ChartConfiguration/initialIndicators`` are added only when it did not.

A saved snapshot that cannot be read, or that another engine or a newer format wrote, is ignored and the chart starts fresh. A snapshot that names a source the chart no longer has restores anyway, and that market shows no data.

ChartKit ships two stores:

- ``ChartStateStore/file(at:)`` writes JSON to a file, creating its folder when it saves.
- ``ChartStateStore/userDefaults(key:suiteName:)`` keeps the snapshot in user defaults, in the standard suite or a named one.

### Write your own store

Any type that conforms to ``ChartStateStore`` can keep the snapshot, with a ``ChartStateStore/load()`` that returns `nil` when nothing is saved:

```swift
/// Keeps the snapshot in memory, which suits previews and tests.
actor MemoryStateStore: ChartStateStore {
    private var snapshot: ChartSnapshot?

    func load() async throws -> ChartSnapshot? { snapshot }
    func save(_ snapshot: ChartSnapshot) async throws { self.snapshot = snapshot }
}
```

### Save and restore by hand

``ChartController/snapshot()`` captures the running chart and ``ChartController/restore(_:)`` replaces its state:

```swift
let snapshot = try await chart.snapshot()
let data = try JSONEncoder().encode(snapshot)

// Later, on this chart or another one:
try await chart.restore(JSONDecoder().decode(ChartSnapshot.self, from: data))
```

``ChartController/restore(_:)`` throws ``ChartError`` with ``ChartError/Code-swift.struct/incompatibleSnapshot`` when another engine or a newer format wrote the snapshot. Both commands need a started chart.

### Recover from a reload

``ChartController/reload()`` restarts the chart from a fresh snapshot of its state. When the system ends the chart's web content process, the chart restarts on its own from the last state it reported.
