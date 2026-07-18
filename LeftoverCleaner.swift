import Cocoa
import Foundation

// MARK: - Data Models

struct JunkItem {
    let name: String
    let path: String
    let category: String
    let sizeBytes: Int64
    let sizeStr: String
    var isSelected: Bool = false
}

struct AppInfo {
    let name: String
    var bundleId: String?
    var names: Set<String>
}

// MARK: - Helpers

func formatSize(_ bytes: Int64) -> String {
    if bytes == 0 { return "0.00 B" }
    let k: Double = 1024
    let sizes = ["B", "KB", "MB", "GB", "TB"]
    let i = Int(floor(log(Double(bytes)) / log(k)))
    let val = Double(bytes) / pow(k, Double(i))
    return String(format: "%.2f %@", val, sizes[i])
}

func getDirSize(url: URL) -> Int64 {
    var size: Int64 = 0
    let fileManager = FileManager.default
    
    // Check if it's a file first
    var isDir: ObjCBool = false
    if fileManager.fileExists(atPath: url.path, isDirectory: &isDir) {
        if let resourceValues = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           let isSym = resourceValues.isSymbolicLink, isSym {
            return 0
        }
        if !isDir.boolValue {
            if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
               let fileSize = attrs[.size] as? NSNumber {
                return fileSize.int64Value
            }
            return 0
        }
    }
    
    if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles], errorHandler: nil) {
        for case let fileUrl as URL in enumerator {
            if let resourceValues = try? fileUrl.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]) {
                if let isSym = resourceValues.isSymbolicLink, isSym {
                    continue
                }
                if let fileSize = resourceValues.fileSize {
                    size += Int64(fileSize)
                }
            }
        }
    }
    return size
}

func makeWritable(path: String, fileManager: FileManager) {
    let url = URL(fileURLWithPath: path)
    var isDir: ObjCBool = false
    if fileManager.fileExists(atPath: path, isDirectory: &isDir) {
        var isSym: Bool = false
        if let resourceValues = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           let isSymLink = resourceValues.isSymbolicLink {
            isSym = isSymLink
        }
        
        if !isSym {
            let addedPerm: UInt16 = isDir.boolValue ? 0o700 : 0o600
            if let attrs = try? fileManager.attributesOfItem(atPath: path),
               let permissions = attrs[.posixPermissions] as? NSNumber {
                let wPerm = permissions.uint16Value | addedPerm
                try? fileManager.setAttributes([.posixPermissions: NSNumber(value: wPerm)], ofItemAtPath: path)
            }
            
            if isDir.boolValue {
                if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: nil) {
                    for case let fileUrl as URL in enumerator {
                        if let resourceValues = try? fileUrl.resourceValues(forKeys: [.isSymbolicLinkKey]),
                           let isSymLink = resourceValues.isSymbolicLink, isSymLink {
                            continue
                        }
                        
                        var isChildDir: ObjCBool = false
                        if fileManager.fileExists(atPath: fileUrl.path, isDirectory: &isChildDir) {
                            let childAddedPerm: UInt16 = isChildDir.boolValue ? 0o700 : 0o600
                            if let itemAttrs = try? fileManager.attributesOfItem(atPath: fileUrl.path),
                               let perm = itemAttrs[.posixPermissions] as? NSNumber {
                                let childWPerm = perm.uint16Value | childAddedPerm
                                try? fileManager.setAttributes([.posixPermissions: NSNumber(value: childWPerm)], ofItemAtPath: fileUrl.path)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    
    var window: NSWindow!
    
    // UI Elements
    var sidebar: NSView!
    var mainArea: NSView!
    
    var reclaimableValLbl: NSTextField!
    var appsScannedValLbl: NSTextField!
    
    var scanBtn: NSButton!
    var deleteBtn: NSButton!
    
    var tabSelector: NSSegmentedControl!
    var selectAllBtn: NSButton!
    
    var tableView: NSTableView!
    var scrollView: NSScrollView!
    var loadingIndicator: NSProgressIndicator!
    var loadingLabel: NSTextField!
    
    // App State
    var cleanableItems: [JunkItem] = []
    var systemItems: [JunkItem] = []
    var displayItems: [JunkItem] = [] // active items shown in table
    var appsScannedCount = 0
    
    let libraryDirs = [
        "Application Support": "~/Library/Application Support",
        "Caches": "~/Library/Caches",
        "Containers": "~/Library/Containers",
        "Group Containers": "~/Library/Group Containers",
        "Saved Application State": "~/Library/Saved Application State",
        "Preferences": "~/Library/Preferences",
        "Logs": "~/Library/Logs",
        "HTTPStorages": "~/Library/HTTPStorages"
    ]
    
    let ignorePrefixes = ["com.apple.", "org.apple.", "com.oracle.", "org.python.", "com.microsoft.system"]
    let ignoreNames: Set<String> = [
        "com.apple", "apple", "system", "microsoft", "google", "adobe", "oracle",
        "git", "ssh", "cargo", "rust", "node", "npm", "yarn", "docker", "homebrew", 
        "brew", "github", "jetbrains", "sublime", "vscode", "python", "pip",
        "python3", "zsh", "bash", "terminal", "finder", "safari", "com.microsoft", 
        "com.google", "webkit", "keychains", "preferences", "accounts", "messages",
        "mail", "addressbook", "caldav", "carddav", "dolly", "hsync", "imagent",
        "identityservices", "syncservices", "com.android", "android", "gemini",
        "antigravity", "antigravity-cli"
    ]
    
    // MARK: - Lifecycle
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupWindow()
        setupUI()
        performScan()
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
    
    // MARK: - Layout Setup
    
    func setupWindow() {
        let windowRect = NSRect(x: 0, y: 0, width: 900, height: 600)
        window = NSWindow(
            contentRect: windowRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "ZeroCleaner"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1.0)
        window.makeKeyAndOrderFront(nil)
        
        NSApp.activate(ignoringOtherApps: true)
    }
    
    func setupUI() {
        guard let contentView = window.contentView else { return }
        
        // Root container StackView
        let rootStack = NSStackView()
        rootStack.orientation = .horizontal
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootStack)
        
        // Sidebar Layout
        sidebar = NSView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor(red: 0.03, green: 0.03, blue: 0.05, alpha: 1.0).cgColor
        
        // Main Area Layout
        mainArea = NSView()
        mainArea.translatesAutoresizingMaskIntoConstraints = false
        
        rootStack.addArrangedSubview(sidebar)
        rootStack.addArrangedSubview(mainArea)
        
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            
            sidebar.widthAnchor.constraint(equalToConstant: 240),
            sidebar.topAnchor.constraint(equalTo: rootStack.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: rootStack.bottomAnchor)
        ])
        
        buildSidebar()
        buildMainArea()
    }
    
    func buildSidebar() {
        // Brand Title
        let brandLbl = NSTextField(labelWithString: "ZeroCleaner")
        brandLbl.font = NSFont.boldSystemFont(ofSize: 24)
        brandLbl.textColor = NSColor(red: 1.0, green: 0.0, blue: 0.5, alpha: 1.0) // neon pink
        brandLbl.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(brandLbl)
        
        // Stats stack
        let statsStack = NSStackView()
        statsStack.orientation = .vertical
        statsStack.spacing = 16
        statsStack.alignment = .leading
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(statsStack)
        
        // Reclaim Card
        let reclaimBox = NSBox()
        reclaimBox.boxType = .custom
        reclaimBox.fillColor = NSColor(white: 1.0, alpha: 0.03)
        reclaimBox.borderColor = NSColor(white: 1.0, alpha: 0.06)
        reclaimBox.borderWidth = 1
        reclaimBox.cornerRadius = 12
        reclaimBox.translatesAutoresizingMaskIntoConstraints = false
        
        let reclaimTitle = NSTextField(labelWithString: "RECLAIMABLE SPACE")
        reclaimTitle.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        reclaimTitle.textColor = NSColor.secondaryLabelColor
        reclaimTitle.translatesAutoresizingMaskIntoConstraints = false
        
        reclaimableValLbl = NSTextField(labelWithString: "0.00 B")
        reclaimableValLbl.font = NSFont.boldSystemFont(ofSize: 18)
        reclaimableValLbl.textColor = NSColor(red: 1.0, green: 0.0, blue: 0.5, alpha: 1.0)
        reclaimableValLbl.translatesAutoresizingMaskIntoConstraints = false
        
        reclaimBox.addSubview(reclaimTitle)
        reclaimBox.addSubview(reclaimableValLbl)
        
        // Scanned Card
        let scannedBox = NSBox()
        scannedBox.boxType = .custom
        scannedBox.fillColor = NSColor(white: 1.0, alpha: 0.03)
        scannedBox.borderColor = NSColor(white: 1.0, alpha: 0.06)
        scannedBox.borderWidth = 1
        scannedBox.cornerRadius = 12
        scannedBox.translatesAutoresizingMaskIntoConstraints = false
        
        let scannedTitle = NSTextField(labelWithString: "APPS SCANNED")
        scannedTitle.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        scannedTitle.textColor = NSColor.secondaryLabelColor
        scannedTitle.translatesAutoresizingMaskIntoConstraints = false
        
        appsScannedValLbl = NSTextField(labelWithString: "0")
        appsScannedValLbl.font = NSFont.boldSystemFont(ofSize: 18)
        appsScannedValLbl.textColor = NSColor.white
        appsScannedValLbl.translatesAutoresizingMaskIntoConstraints = false
        
        scannedBox.addSubview(scannedTitle)
        scannedBox.addSubview(appsScannedValLbl)
        
        statsStack.addArrangedSubview(reclaimBox)
        statsStack.addArrangedSubview(scannedBox)
        
        // Actions
        scanBtn = NSButton(title: "Scan System", target: self, action: #selector(scanClicked))
        scanBtn.bezelStyle = .rounded
        scanBtn.font = NSFont.boldSystemFont(ofSize: 12)
        scanBtn.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(scanBtn)
        
        deleteBtn = NSButton(title: "Delete Selected", target: self, action: #selector(deleteClicked))
        deleteBtn.bezelStyle = .rounded
        deleteBtn.contentTintColor = NSColor.white
        deleteBtn.font = NSFont.boldSystemFont(ofSize: 12)
        deleteBtn.isEnabled = false
        deleteBtn.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(deleteBtn)
        
        // Footer Title
        let footerLbl = NSTextField(labelWithString: "Created with ❤️ by dharunmk")
        footerLbl.font = NSFont.systemFont(ofSize: 10)
        footerLbl.textColor = NSColor.secondaryLabelColor
        footerLbl.alignment = .center
        footerLbl.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(footerLbl)
        
        // Layout constraints
        NSLayoutConstraint.activate([
            brandLbl.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 40),
            brandLbl.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 20),
            
            statsStack.topAnchor.constraint(equalTo: brandLbl.bottomAnchor, constant: 40),
            statsStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15),
            statsStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -15),
            
            reclaimBox.widthAnchor.constraint(equalTo: statsStack.widthAnchor),
            reclaimBox.heightAnchor.constraint(equalToConstant: 64),
            reclaimTitle.topAnchor.constraint(equalTo: reclaimBox.topAnchor, constant: 10),
            reclaimTitle.leadingAnchor.constraint(equalTo: reclaimBox.leadingAnchor, constant: 12),
            reclaimableValLbl.topAnchor.constraint(equalTo: reclaimTitle.bottomAnchor, constant: 4),
            reclaimableValLbl.leadingAnchor.constraint(equalTo: reclaimBox.leadingAnchor, constant: 12),
            
            scannedBox.widthAnchor.constraint(equalTo: statsStack.widthAnchor),
            scannedBox.heightAnchor.constraint(equalToConstant: 64),
            scannedTitle.topAnchor.constraint(equalTo: scannedBox.topAnchor, constant: 10),
            scannedTitle.leadingAnchor.constraint(equalTo: scannedBox.leadingAnchor, constant: 12),
            appsScannedValLbl.topAnchor.constraint(equalTo: scannedTitle.bottomAnchor, constant: 4),
            appsScannedValLbl.leadingAnchor.constraint(equalTo: scannedBox.leadingAnchor, constant: 12),
            
            footerLbl.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -20),
            footerLbl.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            
            deleteBtn.bottomAnchor.constraint(equalTo: footerLbl.topAnchor, constant: -15),
            deleteBtn.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15),
            deleteBtn.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -15),
            deleteBtn.heightAnchor.constraint(equalToConstant: 32),
            
            scanBtn.bottomAnchor.constraint(equalTo: deleteBtn.topAnchor, constant: -12),
            scanBtn.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15),
            scanBtn.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -15),
            scanBtn.heightAnchor.constraint(equalToConstant: 32)
        ])
    }
    
    func buildMainArea() {
        // App Title
        let titleLbl = NSTextField(labelWithString: "ZeroCleaner")
        titleLbl.font = NSFont.boldSystemFont(ofSize: 22)
        titleLbl.textColor = NSColor.white
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(titleLbl)
        
        let subLbl = NSTextField(labelWithString: " residual caches and preferences from uninstalled applications")
        subLbl.font = NSFont.systemFont(ofSize: 11)
        subLbl.textColor = NSColor.secondaryLabelColor
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(subLbl)
        
        let warningLbl = NSTextField(labelWithString: "⚠️ Delete at your own risk. Kindly check items before deleting.")
        warningLbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        warningLbl.textColor = NSColor.systemOrange
        warningLbl.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(warningLbl)
        
        // Tab Selector (Segmented control)
        tabSelector = NSSegmentedControl(labels: ["Cleanable Leftovers", "System Protected"], trackingMode: .selectOne, target: self, action: #selector(tabChanged))
        tabSelector.selectedSegment = 0
        tabSelector.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(tabSelector)
        
        // Control Bar (Select all checkbox)
        selectAllBtn = NSButton(checkboxWithTitle: "Select All", target: self, action: #selector(selectAllClicked))
        selectAllBtn.font = NSFont.systemFont(ofSize: 11)
        selectAllBtn.state = .off
        selectAllBtn.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(selectAllBtn)
        
        // ScrollView and Table
        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(scrollView)
        
        tableView = NSTableView()
        tableView.backgroundColor = NSColor.clear
        tableView.headerView = NSTableHeaderView()
        tableView.cornerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        
        // Columns setup
        let colSelect = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("select"))
        colSelect.title = ""
        colSelect.width = 30
        
        let colName = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        colName.title = "App Name"
        colName.width = 150
        
        let colCategory = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("category"))
        colCategory.title = "Location"
        colCategory.width = 120
        
        let colSize = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        colSize.title = "Size"
        colSize.width = 80
        
        let colPath = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        colPath.title = "Path"
        colPath.width = 240
        
        tableView.addTableColumn(colSelect)
        tableView.addTableColumn(colName)
        tableView.addTableColumn(colCategory)
        tableView.addTableColumn(colSize)
        tableView.addTableColumn(colPath)
        
        scrollView.documentView = tableView
        
        // Loader (Indicator + label)
        loadingIndicator = NSProgressIndicator()
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .regular
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.isDisplayedWhenStopped = false
        mainArea.addSubview(loadingIndicator)
        
        loadingLabel = NSTextField(labelWithString: "Scanning system folders...")
        loadingLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        loadingLabel.textColor = NSColor.secondaryLabelColor
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(loadingLabel)
        
        // Constraints
        NSLayoutConstraint.activate([
            titleLbl.topAnchor.constraint(equalTo: mainArea.topAnchor, constant: 35),
            titleLbl.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 30),
            
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 4),
            subLbl.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 30),
            
            warningLbl.topAnchor.constraint(equalTo: subLbl.bottomAnchor, constant: 6),
            warningLbl.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 30),
            
            tabSelector.topAnchor.constraint(equalTo: warningLbl.bottomAnchor, constant: 18),
            tabSelector.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 30),
            
            selectAllBtn.topAnchor.constraint(equalTo: tabSelector.bottomAnchor, constant: 15),
            selectAllBtn.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 35),
            
            scrollView.topAnchor.constraint(equalTo: selectAllBtn.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor, constant: 30),
            scrollView.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor, constant: -30),
            scrollView.bottomAnchor.constraint(equalTo: mainArea.bottomAnchor, constant: -30),
            
            loadingIndicator.centerXAnchor.constraint(equalTo: mainArea.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: mainArea.centerYAnchor, constant: 20),
            
            loadingLabel.topAnchor.constraint(equalTo: loadingIndicator.bottomAnchor, constant: 12),
            loadingLabel.centerXAnchor.constraint(equalTo: mainArea.centerXAnchor)
        ])
        
        hideLoading()
    }
    
    func showLoading() {
        loadingIndicator.startAnimation(nil)
        loadingIndicator.isHidden = false
        loadingLabel.isHidden = false
        scrollView.isHidden = true
    }
    
    func hideLoading() {
        loadingIndicator.stopAnimation(nil)
        loadingIndicator.isHidden = true
        loadingLabel.isHidden = true
        scrollView.isHidden = false
    }
    
    // MARK: - Actions
    
    @objc func scanClicked() {
        performScan()
    }
    
    @objc func deleteClicked() {
        let selectedCount = cleanableItems.filter { $0.isSelected }.count
        if selectedCount == 0 { return }
        
        let alert = NSAlert()
        alert.messageText = "Confirm Deletion"
        alert.informativeText = "Are you sure you want to permanently delete \(selectedCount) selected item(s)?\nThis cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            // Delete targets
            let fileManager = FileManager.default
            let libPath = (NSHomeDirectory() as NSString).appendingPathComponent("Library")
            
            var deletedCount = 0
            var reclaimedBytes: Int64 = 0
            var failedCount = 0
            
            for index in 0..<cleanableItems.count {
                if cleanableItems[index].isSelected {
                    let path = cleanableItems[index].path
                    
                    // Security boundaries
                    if !path.hasPrefix(libPath) {
                        failedCount += 1
                        continue
                    }
                    if path.contains(".com.apple.containermanagerd.metadata.plist") || path == libPath {
                        failedCount += 1
                        continue
                    }
                    
                    let url = URL(fileURLWithPath: path)
                    if fileManager.fileExists(atPath: path) {
                        let size = getDirSize(url: url)
                        
                        do {
                            var isDir: ObjCBool = false
                            if fileManager.fileExists(atPath: path, isDirectory: &isDir) {
                                if isDir.boolValue {
                                    // Delete contents first, bypassing the metadata.plist
                                    if let contents = try? fileManager.contentsOfDirectory(atPath: path) {
                                        for item in contents {
                                            if item == ".com.apple.containermanagerd.metadata.plist" {
                                                continue
                                            }
                                            let childPath = (path as NSString).appendingPathComponent(item)
                                            let childUrl = URL(fileURLWithPath: childPath)
                                            
                                            makeWritable(path: childPath, fileManager: fileManager)
                                            try? fileManager.removeItem(at: childUrl)
                                        }
                                    }
                                    // Try to remove parent, ignoring failure if metadata.plist remains
                                    try? fileManager.removeItem(at: url)
                                } else {
                                    makeWritable(path: path, fileManager: fileManager)
                                    try fileManager.removeItem(at: url)
                                }
                            }
                            
                            deletedCount += 1
                            reclaimedBytes += size
                        } catch {
                            failedCount += 1
                        }
                    }
                }
            }
            
            let resultAlert = NSAlert()
            resultAlert.messageText = "Cleanup Results"
            var infoText = "Successfully deleted \(deletedCount) item(s).\nReclaimed \(formatSize(reclaimedBytes))."
            if failedCount > 0 {
                infoText += "\nFailed to delete \(failedCount) items due to macOS container locks or system protection."
            }
            resultAlert.informativeText = infoText
            resultAlert.alertStyle = .informational
            resultAlert.addButton(withTitle: "OK")
            resultAlert.runModal()
            
            performScan()
        }
    }
    
    @objc func selectAllClicked() {
        let isChecked = selectAllBtn.state == .on
        for i in 0..<cleanableItems.count {
            cleanableItems[i].isSelected = isChecked
        }
        if tabSelector.selectedSegment == 0 {
            displayItems = cleanableItems
            tableView.reloadData()
        }
        updateReclaimableSpace()
    }
    
    @objc func tabChanged() {
        let tab = tabSelector.selectedSegment
        if tab == 0 {
            displayItems = cleanableItems
            selectAllBtn.isHidden = false
        } else {
            displayItems = systemItems
            selectAllBtn.isHidden = true
        }
        tableView.reloadData()
        
        // Adjust column width after reloading data to avoid layout queries on old indexes
        if tab == 0 {
            tableView.tableColumns[0].width = 30 // show selection checkbox
        } else {
            tableView.tableColumns[0].width = 0  // hide selection checkbox
        }
        updateReclaimableSpace()
    }
    
    @objc func checkboxClicked(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0 && row < cleanableItems.count else { return }
        if tabSelector.selectedSegment == 0 {
            cleanableItems[row].isSelected = (sender.state == .on)
            displayItems = cleanableItems
        }
        updateReclaimableSpace()
    }
    
    // MARK: - Scan Logic
    
    func performScan() {
        showLoading()
        cleanableItems.clear()
        systemItems.clear()
        displayItems.clear()
        tableView.reloadData()
        
        scanBtn.isEnabled = false
        deleteBtn.isEnabled = false
        reclaimableValLbl.stringValue = "0.00 B"
        selectAllBtn.state = .off
        
        // Scan in global queue asynchronously to prevent thread hang
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // Gathers apps
            let apps = self.scanInstalledApps()
            let (bundleIds, appNames, companies) = self.buildAppSignatures(apps)
            
            var foundCleanable: [JunkItem] = []
            var foundSystem: [JunkItem] = []
            let fileManager = FileManager.default
            
            for (category, path) in self.libraryDirs {
                let resolvedPath = (path as NSString).expandingTildeInPath
                guard fileManager.fileExists(atPath: resolvedPath) else { continue }
                
                if let contents = try? fileManager.contentsOfDirectory(atPath: resolvedPath) {
                    for item in contents {
                        if item.hasPrefix(".") { continue }
                        let fullPath = (resolvedPath as NSString).appendingPathComponent(item)
                        
                        let (matched, _) = self.isMatched(name: item, bundleIds: bundleIds, appNames: appNames, companies: companies)
                        if !matched {
                            let itemUrl = URL(fileURLWithPath: fullPath)
                            let size = getDirSize(url: itemUrl)
                            if size < 10 * 1024 * 1024 { continue } // Only show leftovers over 10MB
                            
                            let itemData = JunkItem(
                                name: item,
                                path: fullPath,
                                category: category,
                                sizeBytes: size,
                                sizeStr: formatSize(size),
                                isSelected: false
                            )
                            
                            if self.isIgnored(name: item) || item.lowercased().contains("apple") || item.lowercased().contains("geoservices") {
                                foundSystem.append(itemData)
                            } else {
                                foundCleanable.append(itemData)
                            }
                        }
                    }
                }
            }
            
            foundCleanable.sort(by: { $0.sizeBytes > $1.sizeBytes })
            foundSystem.sort(by: { $0.sizeBytes > $1.sizeBytes })
            
            // UI updates back on main queue
            DispatchQueue.main.async {
                self.appsScannedCount = apps.count
                self.cleanableItems = foundCleanable
                self.systemItems = foundSystem
                
                self.appsScannedValLbl.stringValue = String(apps.count)
                self.scanBtn.isEnabled = true
                
                self.tabChanged() // reload tables and active display
                self.hideLoading()
            }
        }
    }
    
    // MARK: - Signatures Matching Heuristics
    
    func scanInstalledApps() -> [AppInfo] {
        var apps: [AppInfo] = []
        let fileManager = FileManager.default
        let appDirs = [
            "/Applications",
            "/System/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        ]
        
        for dir in appDirs {
            guard fileManager.fileExists(atPath: dir) else { continue }
            if let contents = try? fileManager.contentsOfDirectory(atPath: dir) {
                for item in contents {
                    if item.hasSuffix(".app") {
                        let path = (dir as NSString).appendingPathComponent(item)
                        apps.append(getAppInfo(appUrl: URL(fileURLWithPath: path)))
                    }
                }
            }
        }
        return apps
    }
    
    func getAppInfo(appUrl: URL) -> AppInfo {
        let plistUrl = appUrl.appendingPathComponent("Contents/Info.plist")
        let appName = appUrl.deletingPathExtension().lastPathComponent
        var info = AppInfo(name: appName, bundleId: nil, names: [appName.lowercased()])
        
        if let data = try? Data(contentsOf: plistUrl),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            if let bid = plist["CFBundleIdentifier"] as? String {
                info.bundleId = bid
            }
            if let exe = plist["CFBundleExecutable"] as? String {
                info.names.insert(exe.lowercased())
            }
            if let name = plist["CFBundleName"] as? String {
                info.names.insert(name.lowercased())
            }
            if let disp = plist["CFBundleDisplayName"] as? String {
                info.names.insert(disp.lowercased())
            }
        }
        return info
    }
    
    func buildAppSignatures(_ apps: [AppInfo]) -> (Set<String>, Set<String>, Set<String>) {
        var bundleIds = Set<String>()
        var appNames = Set<String>()
        var companies = Set<String>()
        
        for app in apps {
            if let bid = app.bundleId?.lowercased() {
                bundleIds.insert(bid)
                let parts = bid.components(separatedBy: ".")
                if parts.count > 1 {
                    companies.insert(parts[1])
                    if parts.count > 2 {
                        companies.insert(parts[0] + "." + parts[1])
                    }
                }
            }
            for name in app.names {
                appNames.insert(name)
                // Split alphanumeric names
                let clean = name.map { $0.isLetter || $0.isNumber ? $0 : " " }
                let parts = String(clean).components(separatedBy: " ").filter { $0.count > 2 }
                for p in parts {
                    appNames.insert(p)
                }
            }
        }
        return (bundleIds, appNames, companies)
    }
    
    func isIgnored(name: String) -> Bool {
        let lower = name.lowercased()
        if ignoreNames.contains(lower) { return true }
        for p in ignorePrefixes {
            if lower.hasPrefix(p) { return true }
        }
        return false
    }
    
    func isMatched(name: String, bundleIds: Set<String>, appNames: Set<String>, companies: Set<String>) -> (Bool, String?) {
        let lower = name.lowercased()
        
        if appNames.contains(lower) {
            return (true, "Name match")
        }
        if bundleIds.contains(lower) {
            return (true, "Bundle ID match")
        }
        
        for bid in bundleIds {
            if lower.hasPrefix(bid + ".") {
                return (true, "Sub-bundle")
            }
            if bid.hasPrefix(lower + ".") {
                return (true, "Parent-bundle")
            }
        }
        
        let parts = lower.components(separatedBy: ".")
        if parts.count > 1 {
            let company = parts[0] == "com" || parts[0] == "org" || parts[0] == "net" ? parts[1] : parts[0]
            if companies.contains(company) {
                return (true, "Company bundle")
            }
            for part in parts {
                if appNames.contains(part) {
                    return (true, "Component match")
                }
            }
        } else {
            if companies.contains(lower) {
                return (true, "Company folder")
            }
        }
        
        // Whole word check
        let clean = lower.map { $0.isLetter || $0.isNumber ? $0 : " " }
        let words = String(clean).components(separatedBy: " ")
        for word in words {
            if word.count > 2 && appNames.contains(word) {
                return (true, "Word match")
            }
        }
        
        return (false, nil)
    }
    
    // MARK: - UI Updates Helpers
    
    func updateReclaimableSpace() {
        var total: Int64 = 0
        var count = 0
        for item in cleanableItems {
            if item.isSelected {
                total += item.sizeBytes
                count += 1
            }
        }
        reclaimableValLbl.stringValue = formatSize(total)
        deleteBtn.isEnabled = (count > 0)
    }
    
    // MARK: - NSTableView Data Source & Delegate
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        return displayItems.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn else { return nil }
        guard row >= 0 && row < displayItems.count else { return nil }
        let item = displayItems[row]
        let id = col.identifier.rawValue
        
        if id == "select" {
            // Checkbox for selection
            if tabSelector.selectedSegment == 0 {
                let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkboxClicked(_:)))
                button.state = item.isSelected ? .on : .off
                button.tag = row
                return button
            }
            return nil
        } else {
            // Text cell
            let textField = NSTextField(labelWithString: "")
            textField.font = NSFont.systemFont(ofSize: 12)
            textField.textColor = NSColor.white
            
            if id == "name" {
                textField.stringValue = item.name
                textField.font = NSFont.boldSystemFont(ofSize: 12)
            } else if id == "category" {
                textField.stringValue = item.category
                textField.textColor = NSColor.lightGray
            } else if id == "size" {
                textField.stringValue = item.sizeStr
                textField.textColor = tabSelector.selectedSegment == 0 ? NSColor(red: 1.0, green: 0.0, blue: 0.5, alpha: 1.0) : NSColor.lightGray
                textField.font = NSFont.boldSystemFont(ofSize: 12)
            } else if id == "path" {
                textField.stringValue = item.path
                textField.textColor = NSColor.secondaryLabelColor
                textField.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            }
            return textField
        }
    }
    
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        return 24
    }
}

// MARK: - Extensions

extension Array {
    mutating func clear() {
        self.removeAll()
    }
}

// MARK: - Main Execution

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
