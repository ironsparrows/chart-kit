# Contributing to ChartKit

## Build and test

ChartKit needs Xcode 27 (Swift 6.4). The tests run on macOS; the engine tests load the real Vela bundle in a `WKWebView`.

```sh
swift build
swift test
xcodebuild build -scheme chart-kit -destination 'generic/platform=iOS Simulator' -quiet
xcodebuild docbuild -scheme chart-kit -destination 'generic/platform=macOS'
```

Tests use Swift Testing. Each file holds one `@Suite` named after the file, and each test is named with a sentence in backticks. Code samples in `README.md` and the DocC articles are copied into `Tests/ChartKitTests/DocumentationSamplesTests.swift`, so change both together.

The demo app is `Demo/Demo.xcodeproj`; it uses the package from this folder.

## Upgrading Vela

ChartKit pins Vela exactly and checks the built bundle in, so apps never run npm. Node.js is needed only to rebuild it.

1. Rebuild the bundle, the notices and the licence texts:

   ```sh
   Scripts/build-vela-bundle.sh <version>
   ```

2. Run the licence guard against the new metafile:

   ```sh
   node Scripts/vela-bundle/check-licenses.mjs Scripts/vela-bundle/meta.json
   ```

   It fails if the bundle holds Vela's AGPL scripting packages or Vela Pro, or a package whose licence is not MIT, Apache-2.0, ISC, BSD-2-Clause or BSD-3-Clause.

3. Walk the checklist in [ARCHITECTURE.md](ARCHITECTURE.md#upgrading-vela) against the new version, run the full test suite, and update the version in `README.md` and the DocC `Licensing` article.

Never add code that turns off Vela's attribution mark, and never bundle code under the AGPL or another licence outside the list above.

## Commits

Commits follow [Conventional Commits](https://www.conventionalcommits.org): a `feat:`, `fix:`, `refactor:`, `test:`, `docs:` or `chore:` subject that describes the change as it now exists, then a `Summary:` line and up to five bullets on what the code does. Keep one feature or fix per commit.
