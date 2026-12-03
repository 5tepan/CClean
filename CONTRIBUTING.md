# Contributing to DirPrism

Reports and pull requests in English or Russian are welcome.

- For ordinary bugs, [open an issue](https://github.com/5tepan/CClean/issues). Include your macOS version, what you expected, and steps using sample files or redacted paths.
- For a possible security issue or unintended file removal, use the [private reporting instructions](SECURITY.md).
- Discuss changes to file access, cleanup rules, or recovery before implementing them. Use disposable files in a temporary directory when testing file operations.
- Keep pull requests focused and include what you checked.

Open `CClean.xcodeproj` in Xcode and run the **CClean** scheme. Check formatting with `xcrun swift format lint --strict --recursive DirPrism`.
