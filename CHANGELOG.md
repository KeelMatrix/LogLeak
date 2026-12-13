# Changelog

All notable changes to this project are documented here.

## [Unreleased]

### Fixed

- The [quick start](README.md#install) now specifies a compatible logging package version so new .NET 8 and .NET 9 apps build with warnings treated as errors.

## [0.1.1] - 2026-12-13

### Changed

- LogLeak can share `KeelMatrix.Telemetry` 0.1.1 or any later 0.1.x patch with other packages.
- The .NET Standard 2.0 asset now requires `System.Text.Json` 10.0.16 or later, even with `KeelMatrix.Telemetry` 0.1.1.
- Both targets now require `Microsoft.Extensions.Logging.Abstractions` 8.0.3 or later, up from 8.0.2.

## [0.1.0] - 2026-09-23

### Added

- Bounded, exact-literal verification of registered test-only sentinel values at the `Microsoft.Extensions.Logging` provider boundary, covering formatted messages, source-generated `LoggerMessage` calls, direct string structured properties, nested scopes, and exception representations.
- Safe leak findings that identify registration labels, broad leak locations, and available logging metadata without retaining or emitting sentinel values, complete messages, exception payloads, or surrounding state.
- Explicit fail-closed `Inconclusive` outcomes for capture, payload, inspection-unit, finding, event, callback, and same-probe reentrancy limits across the `net8.0` and `netstandard2.0` package assets.
- Test-framework-neutral integration with ordinary `ILogger` and ASP.NET Core setups, with best-effort telemetry after clean verification and no network requirement for core verification.
