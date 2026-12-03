# Privacy and security

## File access

DirPrism scans folders you choose and processes the results on your Mac. The Release build requests read-only access to the selected folders. It has no application backend or analytics. The Debug cleanup lab uses sample files and stores its operation journal locally.

## Scan history and updates

Scan history is off by default. When enabled in the Help menu, DirPrism keeps up to 25 complete scans in its local app container. Each record includes the folder name, a hash of the full path for comparisons, the scan time, logical size, and file count. You can clear the saved history and the current session's comparison in the same dialog.

The update command opens the GitHub Releases page in your browser when you click it. DirPrism performs no background update checks or automatic installs.

## Report a security issue

If DirPrism appears to access files outside the selected folder, move files without approval, or expose private data, [send a private report](https://github.com/5tepan/CClean/security/advisories/new). Include the DirPrism version, your macOS version, what happened, and the smallest example you can reproduce with disposable files. Remove personal file names and paths from screenshots and logs.

О возможной уязвимости можно [сообщить приватно на русском](https://github.com/5tepan/CClean/security/advisories/new). Укажи версию DirPrism, версию macOS и шаги, которые можно повторить на тестовых файлах.
