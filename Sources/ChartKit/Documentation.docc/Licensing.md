# Licensing

Understand the licences ChartKit ships under and what an app that uses it must do.

## Overview

ChartKit is open source under the Apache License 2.0, and so is the chart engine it bundles. The package's `LICENSE`, `NOTICE`, `THIRD_PARTY_NOTICES.md` and `LICENSES/` files hold the full texts.

### ChartKit

ChartKit is licensed under the Apache License 2.0. Its copyright and licence are in the package's `LICENSE` and `NOTICE` files.

### Bundled JavaScript

ChartKit bundles Vela 0.11.1 by LuxAlgo, which is licensed under the Apache License 2.0, and the JavaScript packages Vela depends on, each under its own licence (MIT or Apache-2.0). `THIRD_PARTY_NOTICES.md` lists every bundled package with its version and licence and reproduces Vela's NOTICE in full. `LICENSES/` holds each package's licence text.

### What your app must do

An app that ships ChartKit must:

- include ChartKit's `LICENSE` and `NOTICE`, `THIRD_PARTY_NOTICES.md` and every licence text in `LICENSES/` in its acknowledgements or licences screen;
- keep Vela's attribution mark visible on every screen that shows a chart.

The MIT and Apache licences of the bundled packages require their text to travel with the app, so the files in `LICENSES/` belong in the acknowledgements as well as the notices. None of these files is copied into your app's bundle: take them from the ChartKit package checkout, the folder Xcode shows for ChartKit under Package Dependencies.

ChartKit always draws Vela's attribution mark on the chart. It never turns the mark off and has no API to hide it, so make sure your own views don't cover it. The mark links to the Vela project page, which opens outside the app through ``ChartConfiguration/openURL``; it is the only link that leaves the chart.

### What is not included

The bundle contains no AGPL code: Vela's AGPL scripting addon is not included, and neither is Vela Pro. The script that builds the bundle fails if either appears, or if any bundled package has a licence other than MIT, Apache-2.0, ISC, BSD-2-Clause or BSD-3-Clause.
