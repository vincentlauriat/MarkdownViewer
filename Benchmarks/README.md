# Native Markdown analysis

Run `./Benchmarks/run-benchmarks.sh` from the repository root on macOS with Xcode.
It compiles the production outline and web pipeline helpers with Swift optimization
enabled, generates deterministic ASCII Markdown in memory and prints JSON to stdout.

The sample in `baseline.json` was recorded on 2026-12-19, macOS 27.4 arm64, Xcode
27.1, during v0.11 development. Each size gets one warm-up and 20 measured runs.
The median averages the middle pair and p95 uses the nearest rank. Each pass counts
words after stripping YAML, builds the outline and serializes the text for JavaScript.
The numbers exclude disk access, app startup, WebKit and rendering. Repeat on the same
hardware under similar load before drawing performance conclusions.
