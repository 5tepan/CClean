# DirPrism features and cleanup rules

*English · [Русский](GUIDE.ru.md)*

These features were added after version 0.1.0 and are available when you build the current source.

## Folder analysis

- **Space Overview** lists up to five of the largest immediate subfolders. A second complete scan of the same folder shows the change in logical size. Incomplete and cancelled scans do not replace the comparison baseline.
- **Find Duplicates…** compares SHA-256 hashes of files of the same size and can reveal the results in Finder. Hard-linked paths and cloud-only items are reported separately and skipped. Symbolic links are also skipped. Matches reflect the files at the time of the check.
- **Help → Scan History…** optionally saves up to 25 complete scans on your Mac. Saving is off by default. Turning it off stops new entries. Clearing history removes saved results and the current session's comparison.

## Developer caches

DirPrism recognizes these paths under your home folder and displays them for review. Location and name help explain the category. A transfer would also require verified contents, ownership, and app activity.

- **Xcode build cache** at `~/Library/Developer/Xcode/DerivedData/<project>/Build`. The next build may take longer after the cache is removed.
- **Xcode index** at `~/Library/Developer/Xcode/DerivedData/<project>/Index.noindex`. Search and completion may be limited while Xcode recreates it.
- **Xcode module cache** at `~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex`. The next build will recompile cached modules.
- **SwiftPM repository cache** at `~/Library/Caches/org.swift.swiftpm/repositories`. SwiftPM may download dependencies again. Offline builds may fail until then.

Example warning shown for the SwiftPM cache. “SwiftPM may need to download dependencies again. Offline builds may fail until then.”

The Debug Trash lab accepts only disposable samples created by the lab. If you exclude a sample after reviewing a plan, it stays in place and the journal explains why it was skipped.

## Possible app leftovers

Choose `~/Library` or one of its app-data folders, then open **Review App Data…**. Enter a full app identifier such as `com.example.App`. Use **⇧⌘G** in the folder picker to enter the Library path.

Results distinguish a matching identifier in a standard location from a shared container or a name-only match. If macOS finds no available app, it may still be installed elsewhere. You can reveal the results in Finder. The review offers no transfer action.

## Updates and feedback

**Help → Check for Updates on GitHub…** opens the releases page in your browser. Scan results and history stay on your Mac. [Privacy details](SECURITY.md)

If a workflow is unclear, [open an issue](https://github.com/5tepan/CClean/issues) with your macOS version, what you tried, and what you expected. Use [private reporting](https://github.com/5tepan/CClean/security/advisories/new) for suspected data loss or exposure.
