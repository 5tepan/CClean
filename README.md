# DirPrism

*English · [Русский](README.ru.md)*

DirPrism is an open-source macOS app for finding what takes up space in a folder. Choose a folder in Finder's file picker to see the size of its files and subfolders, search by name, and reveal items in Finder. Scans run locally and can be stopped.

[![MIT license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![macOS CI](https://github.com/5tepan/CClean/actions/workflows/ci.yml/badge.svg)](https://github.com/5tepan/CClean/actions/workflows/ci.yml)

## Project status

DirPrism is an early prototype. The Release build analyzes folders with read-only access. The Debug build also contains a cleanup lab that uses sample files. DirPrism reports logical file sizes and shows when an inaccessible item makes the results incomplete.

The deployment target is macOS 14. Runtime checks so far used Apple Silicon on macOS 26.5.1.

## Install on your Mac

Download **DirPrism-0.1.0-macos-arm64.zip** from [GitHub Releases](https://github.com/5tepan/CClean/releases/tag/v0.1.0). This build is for Macs with Apple silicon.

**Before downloading.** We publish DirPrism directly on GitHub. The build has no Apple-issued developer signature and has not been submitted to Apple's software check for distribution. On first launch, your Mac may ask you to decide whether you trust this copy.

1. Unzip the download and drag **DirPrism** into **Applications**.
2. Open **DirPrism**. If it opens, you're done.
3. If your Mac says it can't verify the app or its developer, close the message and go to ** → System Settings → Privacy & Security**.
4. Scroll down to **Security**. If you got the ZIP from the project page and trust that copy, find the message for **DirPrism**, choose **Open Anyway**, and confirm.

The exception applies to DirPrism. If macOS says the app is damaged or will harm your computer, stop and [report the problem](https://github.com/5tepan/CClean/issues). [Apple's guide to opening apps](https://support.apple.com/en-us/102445)

## Build from source

Open `CClean.xcodeproj` in Xcode and run the **CClean** scheme. The project uses Swift 6 and has no third-party dependencies.

## Project links

- [Features and cleanup rules](GUIDE.md)
- [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md)
- [Privacy and security reporting](SECURITY.md)
- [MIT license](LICENSE)
