# Changelog

## 0.2.0 — 2026-12-03

- Added a largest-folder overview, comparison with a prior complete scan, and read-only duplicate checking by file contents.
- Recognize the Xcode module cache and SwiftPM repository cache in the analyzer and explain their recovery cost. The Debug Trash lab applies saved sample exclusions during review and transfer.
- Added read-only app data review by bundle identifier, with separate explanations for shared folders and name-only matches.
- Added optional local scan history with a clear-history action and a manual link to updates on GitHub.

## 0.1.0 — 2026-12-03

- Published the first Apple silicon build as DirPrism. The app analyzes selected folders with read-only access.

- Added local folder analysis with progressive results, cancellation, search, and Finder integration.
- Added explanations for skipped items and incomplete results.
- Added rules that explain cleanup eligibility and risk in the analyzer.
- Added a Debug-only lab for exercising reviewed Trash transfers on sample files and inspecting the local operation journal.
- Added a diagnostic report preview with app and macOS versions and a scan error code. It can be copied without including file names or paths.
- Added automated checks for folder scans, cleanup rules, and journal recovery, and UI tests for the start screen, permission errors, and cleanup review.
