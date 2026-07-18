# ZeroCleaner

<p align="center">
  <img src="icon.jpg" width="160" height="160" alt="ZeroCleaner Icon">
</p>

<p align="center">
  <b>A native Apple Silicon (arm64) macOS disk utility built in Swift for cleaning leftovers from uninstalled applications.</b>
</p>

---

ZeroCleaner is a lightweight, high-performance utility designed to scan user Library paths and safely purge residual cache files, application support directories, preferences, logs, and other remnants left behind by uninstalled applications.

Built programmatically in native **Swift (Cocoa/AppKit)**, the application starts in less than 10 milliseconds, bypasses browser/sandbox overhead, and operates 100% locally on your machine.

---

## ✨ Features

*   **Apple Silicon Native**: Compiled natively targeting the `arm64-apple-macosx` architecture, running with optimal efficiency.
*   **Asynchronous Background Scanning**: Spawns filesystem traversals and size calculations on a background thread (`DispatchQueue.global`). The main AppKit event loop remains fully responsive, preventing the macOS "Not Responding" beachball state.
*   **Enhanced Permission-Override Deletion**: Wipes leftover directories recursively by stripping posix write-protect attributes. Safely handles macOS App Sandbox containers (under `~/Library/Containers/`) by bypassing System Integrity Protected files like `.com.apple.containermanagerd.metadata.plist` and ignoring symlinks to user directories to prevent TCC access prompts.
*   **Size Filtering (>10 MB)**: Automatically ignores minor logs and empty plists under 10 MB to only present high-impact cleanable folders.
*   **System Protection Safety**: Safeguards critical macOS system services (such as Apple Maps caches or timer daemons) by locking them as read-only items in a dedicated tab.


---

## 💿 Installation

The easiest way to install is downloading the compiled DMG installer:

1. Download **`ZeroCleaner.dmg`** from the **[Releases](https://github.com/dharunmk/ZeroCleaner/releases)** section.
2. Double-click the DMG to mount it.
3. Drag **ZeroCleaner.app** into the **Applications** folder shortcut.
4. Launch it from your Applications folder or Spotlight!

---

## 🛠️ Build from Source

If you wish to compile ZeroCleaner manually from the terminal:

1. Ensure the Swift compiler is installed:
   ```bash
   swiftc --version
   ```
2. Create the standard macOS App Bundle directory structure:
   ```bash
   mkdir -p "ZeroCleaner.app/Contents/MacOS"
   mkdir -p "ZeroCleaner.app/Contents/Resources"
   ```
3. Compile the Swift Cocoa file targeting Apple Silicon (minimum macOS Big Sur 11.0):
   ```bash
   swiftc -O -target arm64-apple-macosx11.0 LeftoverCleaner.swift -o "ZeroCleaner.app/Contents/MacOS/ZeroCleaner"
   ```
4. Copy application metadata (`Info.plist`) and the generated `AppIcon.icns` file into their respective target bundle paths (`Contents/Info.plist` and `Contents/Resources/AppIcon.icns`).

---

## 🔒 Privacy & Offline Execution
ZeroCleaner runs **100% locally and completely offline**:
*   **Zero Network Activity**: No analytics, telemetry, or remote API calls are executed. The app has no network client integrations.
*   **Local Processing**: Filesystem scanning, size calculations, and deletions are processed strictly on your local hardware. No paths, file names, or metadata are ever transmitted off your device.

---

## ⚖️ Safety & Security Boundaries
To prevent accidental deletions, ZeroCleaner enforces that any target path selected:
*   Must reside strictly within the user's home Library folder (`~/Library/`).
*   Cannot target critical system configuration plist metadata files.
*   Cannot delete root system folders.
*   **Symlink Protection**: Automatically bypasses directory symbolic links pointing to user folders (e.g. `Desktop`, `Downloads`, `Movies`) during size scanning and permission overrides to prevent unexpected TCC prompts and protect target directories from alteration.

---

## 📝 License
Created with ❤️ by **dharunmk**. Feel free to use and contribute!
