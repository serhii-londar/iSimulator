//
//  Device.swift
//  iSimulator
//
//  Created by 靳朋 on 2017/8/23.
//  Copyright © 2017年 niels.jin. All rights reserved.
//

import Foundation
import Security
import SQLite3

class Device: Decodable {
    enum State: String, Decodable {
        case booted = "Booted"
        case shutdown = "Shutdown"
    }
    var state = State.shutdown
    var availability = Availability.unavailable
    var name = ""
    var udid = ""
    var applications: [Application] = []
    var appGroups: [AppGroup] = []
    // 当设备为iPhone时候，配对的watch
    var pairs: [Device] = []
    // 当设备为watch的时候，配对UDID
    var pairUDID: String?
    var dataPathSize: UInt64 = 0
    var logPath: String?
    private let sizeLock = NSLock()
    private var _cachedTotalSize: UInt64?
    private var cachedTotalSize: UInt64? {
        get {
            sizeLock.lock()
            defer { sizeLock.unlock() }
            return _cachedTotalSize
        }
        set {
            sizeLock.lock()
            _cachedTotalSize = newValue
            sizeLock.unlock()
        }
    }
    weak var runtime: Runtime!
    /// 用于监控Device被抹掉的改变
    var deviceURL: URL {
        return Device.url.appendingPathComponent(self.udid)
    }
    var dataURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/data")
    }
    var logURL: URL? {
        if let logPath = logPath, !logPath.isEmpty {
            return URL(fileURLWithPath: logPath)
        }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/CoreSimulator/\(self.udid)")
    }
    var sandboxURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/data/Containers/Data/Application")
    }
    var bundleURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/data/Containers/Bundle/Application")
    }
    var appGroupURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/data/Containers/Shared/AppGroup")
    }
    /// 用于监控Device状态
    var infoURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/device.plist")
    }
    
    enum CodingKeys: String, CodingKey {
        case state
        case availability
        case isAvailable
        case name
        case udid
        case dataPathSize
        case logPath
    }
    
    init() {}
    
    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let stateStr = try container.decodeIfPresent(String.self, forKey: .state),
           let parsedState = State(rawValue: stateStr) {
            state = parsedState
        } else {
            state = .shutdown
        }
        if let avail = try container.decodeIfPresent(Availability.self, forKey: .availability) {
            availability = avail
        } else if let isAvail = try container.decodeIfPresent(Bool.self, forKey: .isAvailable) {
            availability = isAvail ? .available : .unavailable
        } else {
            availability = .unavailable
        }
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        udid = try container.decodeIfPresent(String.self, forKey: .udid) ?? ""
        dataPathSize = try container.decodeIfPresent(UInt64.self, forKey: .dataPathSize) ?? 0
        logPath = try container.decodeIfPresent(String.self, forKey: .logPath)
    }
    
    var dataReportDic: [String: String] {
        return ["n": name, "id": udid]
    }
}

extension Device {
    
    static let url: URL = {
        let userLibraryURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return userLibraryURL.appendingPathComponent("Developer/CoreSimulator/Devices")
    }()
    
    static let setURL: URL = {
        return url.appendingPathComponent("device_set.plist")
    }()
}

// MARK: - Disk Size
extension Device {
    /// Size of the simulator's data directory (`dataPath`) in bytes.
    var dataSize: UInt64 {
        if dataPathSize > 0 {
            return dataPathSize
        }
        return FileManager.default.directorySize(at: dataURL)
    }

    /// Total size of the simulator on Mac (device directory + logs) in bytes.
    var totalSize: UInt64 {
        if let cached = cachedTotalSize {
            return cached
        }
        let fm = FileManager.default
        let nonDataSize = fm.directorySize(at: deviceURL, excluding: "data")
        let logsSize = logURL.map { fm.directorySize(at: $0) } ?? 0
        let total = dataSize + nonDataSize + logsSize
        cachedTotalSize = total
        return total
    }

    var formattedDataSize: String {
        return ByteCountFormatter.string(fromByteCount: Int64(dataSize), countStyle: .file)
    }

    var fastFormattedDataSize: String {
        if dataPathSize > 0 {
            return ByteCountFormatter.string(fromByteCount: Int64(dataPathSize), countStyle: .file)
        }
        return "---"
    }

    var formattedTotalSize: String {
        return ByteCountFormatter.string(fromByteCount: Int64(totalSize), countStyle: .file)
    }

    var fastFormattedSize: String {
        if let cached = cachedTotalSize {
            return ByteCountFormatter.string(fromByteCount: Int64(cached), countStyle: .file)
        }
        if dataPathSize > 0 {
            return ByteCountFormatter.string(fromByteCount: Int64(dataPathSize), countStyle: .file)
        }
        return "---"
    }
}

// MARK: - device Action
extension Device {
    static func simctlError(_ result: (status: Int32, outStr: String, err: String), fallback: String) -> NSError {
        let message = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return NSError(
            domain: "iSimulator.Device",
            code: Int(result.status),
            userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? fallback : message]
        )
    }

    func boot(openApp: Bool = true) throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "boot", self.udid)
        if result.status != 0 && !result.err.contains("Unable to boot device in current state: Booted") {
            throw Device.simctlError(result, fallback: "Failed to boot simulator")
        }
        if openApp {
            shell("/usr/bin/open", arguments: "-a", "simulator")
        }
    }
    
    func shutdown() throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "shutdown", self.udid)
        if result.status != 0 && !result.err.contains("Unable to shutdown device in current state: Shutdown") {
            throw Device.simctlError(result, fallback: "Failed to shutdown simulator")
        }
    }
    
    func erase() throws {
        if self.state == .booted {
            try? self.shutdown()
        }
        var result = shellResult("/usr/bin/xcrun", arguments: "simctl", "erase", self.udid)
        if result.status != 0 {
            try? self.shutdown()
            Thread.sleep(forTimeInterval: 0.3)
            result = shellResult("/usr/bin/xcrun", arguments: "simctl", "erase", self.udid)
        }
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to erase simulator")
        }
    }
    
    func delete() throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "delete", self.udid)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to delete simulator")
        }
    }
    
    func installApp(_ app: Application) throws {
        if self.state == .shutdown {
            try self.boot()
        }
        _ = shellResult("/usr/bin/xcrun", arguments: "simctl", "terminate", self.udid, app.bundleID)
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "install", self.udid, app.appUrl.path)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to install \(app.bundleDisplayName)")
        }
    }
    
    func launch(appBundleId: String) throws {
        if self.state == .shutdown {
            try self.boot()
        }
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "launch", self.udid, appBundleId)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to launch app")
        }
    }
    
    func unpair() throws {
        if let udid = self.pairUDID {
            let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "unpair", udid)
            if result.status != 0 {
                throw Device.simctlError(result, fallback: "Failed to unpair watch")
            }
        }
    }
    func pair(to device: Device) throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "pair", self.udid, device.udid)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to pair watch")
        }
    }
    
    enum Appearance: String {
        case light
        case dark
    }

    func setAppearance(_ appearance: Appearance) throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "ui", self.udid, "appearance", appearance.rawValue)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to set appearance")
        }
    }

    func overrideStatusBar() throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "status_bar", self.udid, "override",
              "--time", "9:41",
              "--dataNetwork", "wifi",
              "--wifiMode", "active",
              "--wifiBars", "3",
              "--cellularMode", "active",
              "--cellularBars", "4",
              "--batteryState", "charged",
              "--batteryLevel", "100")
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to override status bar")
        }
    }

    func clearStatusBar() throws {
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "status_bar", self.udid, "clear")
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to clear status bar")
        }
    }

    func openURL(_ urlString: String) throws {
        if self.state == .shutdown {
            try self.boot()
        }
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "openurl", self.udid, urlString)
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to open URL")
        }
    }

    func installCertificate(at url: URL, isRoot: Bool) throws {
        try installCertificates(at: [url], isRoot: isRoot, headless: false)
    }

    func installCertificates(at urls: [URL], isRoot: Bool, headless: Bool = false) throws {
        let wasShutdown = self.state == .shutdown
        if wasShutdown {
            try self.boot(openApp: !headless)
        }
        defer {
            if headless && wasShutdown {
                try? self.shutdown()
            }
        }
        let subcommand = isRoot ? "add-root-cert" : "add-cert"
        for url in urls {
            let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "keychain", self.udid, subcommand, url.path)
            if result.status != 0 {
                throw Device.simctlError(result, fallback: "Failed to install certificate")
            }
        }
    }

    func resetKeychain() throws {
        if self.state == .shutdown {
            try self.boot()
        }
        let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "keychain", self.udid, "reset")
        if result.status != 0 {
            throw Device.simctlError(result, fallback: "Failed to reset keychain")
        }
    }

    struct InstalledCertificate {
        let sha256Hex: String
        let commonName: String
        let notAfter: Date?
    }

    var trustStoreURL: URL {
        return dataURL.appendingPathComponent("private/var/protected/trustd/private/TrustStore.sqlite3")
    }

    func installedRootCertificates() -> [InstalledCertificate] {
        let dbPath = trustStoreURL.path
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return []
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = db else {
            return []
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let query = "SELECT hex(sha256), data FROM tsettings"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var certificates: [InstalledCertificate] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let sha256Hex: String
            if let cString = sqlite3_column_text(stmt, 0) {
                sha256Hex = String(cString: cString)
            } else {
                sha256Hex = ""
            }

            guard let bytes = sqlite3_column_blob(stmt, 1) else { continue }
            let byteCount = Int(sqlite3_column_bytes(stmt, 1))
            guard byteCount > 0 else { continue }

            let data = Data(bytes: bytes, count: byteCount)
            guard let secCert = SecCertificateCreateWithData(nil, data as CFData) else { continue }

            let summary = (SecCertificateCopySubjectSummary(secCert) as String?) ?? String(sha256Hex.prefix(16))
            var notAfter: Date?
            if let values = SecCertificateCopyValues(secCert, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [CFString: Any],
               let entry = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any],
               let rawTime = entry[kSecPropertyKeyValue] as? NSNumber {
                notAfter = Date(timeIntervalSinceReferenceDate: rawTime.doubleValue)
            }

            certificates.append(InstalledCertificate(sha256Hex: sha256Hex, commonName: summary, notAfter: notAfter))
        }

        return certificates.sorted { $0.commonName.localizedCaseInsensitiveCompare($1.commonName) == .orderedAscending }
    }
}

extension Device {
    
    func updateAppGroups(with cache: AppGroupCache) {
        let appGroupContents = (try? FileManager.default.contentsOfDirectory(at: appGroupURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants])) ?? []
        var appGroups: [AppGroup] = []
        appGroupContents.enumerated().forEach { (offset, url) in
            let group = cache.groups.first { (appGroup) -> Bool in
                appGroup.fileURL == url
            }
            if let appGroup = group {
                appGroups.append(appGroup)
            } else {
                if let id = identifier(with: url) {
                    let appGroup = AppGroup.init(fileURL: url, id: id)
                    appGroups.append(appGroup)
                }
            }
        }
        appGroups = appGroups.filter { !$0.id.contains("com.apple") }
        self.appGroups = appGroups
        DispatchQueue.main.async {
            self.appGroups.forEach{ $0.createLinkDir(device: self) }
        }
    }
}


// MARK: - 获取APP：方式1
extension Device {
    
    func updateApps(with cache: ApplicationCache) {
        let bundleContents = (try? FileManager.default.contentsOfDirectory(at: bundleURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants])) ?? []
        
        let sandboxContents = (try? FileManager.default.contentsOfDirectory(at: sandboxURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants])) ?? []
        
        var apps: [Application] = []
        
        // 优先从缓存中取
        var newBundles = [URL]()
        bundleContents.enumerated().forEach { (offset, url) in
            if let app = cache.urlAndAppDic[url] {
                app.device = self
                apps.append(app)
            } else if cache.ignoreURLs.contains(url) {
                //忽略
            } else {
                newBundles.append(url)
            }
        }
        
        var newSandboxs = [URL]()
        sandboxContents.enumerated().forEach { (offset, url) in
            if cache.sandboxURLs.contains(url) || cache.ignoreURLs.contains(url) {
                //忽略
            } else {
                newSandboxs.append(url)
            }
        }
        
        let idAndBundleUrlDic = identifierAndUrl(with: newBundles)
        var idAndSandboxUrlDic = identifierAndUrl(with: newSandboxs)
        
        idAndBundleUrlDic.forEach { (bundleID, bundleDirUrl) in
            guard let sandboxDirUrl = idAndSandboxUrlDic.removeValue(forKey: bundleID) else {
                return
            }
            if let app = Application(bundleID: bundleID, bundleDirUrl: bundleDirUrl, sandboxDirUrl: sandboxDirUrl){
                app.device = self
                apps.append(app)
            } else {
                cache.ignoreURLs.insert(bundleDirUrl)
            }
        }
        idAndSandboxUrlDic.forEach({ (_, url) in
            cache.ignoreURLs.insert(url)
        })
        self.applications = apps
        // ⚠️⚠️所有app赋值成功后，再创建linkDir，否则无法判断app.bundleDisplayName是否重复⚠️⚠️
        DispatchQueue.main.async {
          self.applications.forEach{ $0.createLinkDir() }
        }
    }
    
    private func identifierAndUrl(with urls: [URL]) -> [String: URL] {
        var dic: [String: URL] = [:]
        urls.forEach { (url) in
            if let identifier = self.identifier(with: url) {
                dic[identifier] = url
            }
        }
        return dic
    }
    
    private func identifier(with url: URL) -> String? {
        if let contents = NSDictionary(contentsOf: url.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")),
            let identifier = contents["MCMMetadataIdentifier"] as? String {
            return identifier
        }
        return nil
    }
}

// MARK: - 获取安装的APP：方式2，暂未使用
extension Device {
    
    private var iconStateURL: URL {
        return Device.url.appendingPathComponent("\(self.udid)/data/Library/SpringBoard/IconState.plist")
    }
    
    private func allApps2() -> [Application] {
        var apps: [Application] = []
        guard let dic = NSDictionary(contentsOf: iconStateURL) as? [String: Any] else {
            return []
        }
        let icons = getAllAppIds(from: dic)
        icons.forEach { (id) in
            let dic = fetchAppInfo(deviceId: self.udid, appBunldId: id)
            guard let bundleID = dic["CFBundleIdentifier"] as? String,
                let bundleDirStr = dic["CFBundleIdentifier"] as? String,
                let bundleDirUrl = URL(string: bundleDirStr),
                let sandboxDirStr = dic["DataContainer"] as? String,
                let sandboxDirUrl = URL(string: sandboxDirStr),
                let app = Application(bundleID: bundleID, bundleDirUrl: bundleDirUrl, sandboxDirUrl: sandboxDirUrl) else {
                    return
            }
            apps.append(app)
        }
        return apps
    }
    
    //⚠️⚠️simctl appinfo返回的数据格式不是json, 且device必须是booted的，否则获取不到信息⚠️⚠️
    private func fetchAppInfo(deviceId: String, appBunldId: String) -> [String: Any] {
        let jsonStr = shell("/usr/bin/xcrun", arguments: "simctl", "appinfo", deviceId, appBunldId).outStr
        let data = jsonStr.data(using: .utf8, allowLossyConversion: true)
        if let data = data {
            let parsedJSON = try? JSONSerialization.jsonObject(with: data, options: .allowFragments)
            if let dic = parsedJSON as? [String: Any]{
                return dic
            }
        }
        return [:]
    }
    
    private func getAllAppIds(from dic: [String: Any]) -> [String] {
        guard let iconLists = dic["iconLists"] as? [[Any]] else {
            return []
        }
        var icons: [String] = []
        iconLists.forEach { (page) in
            page.forEach({ (item) in
                if let id = item as? String,
                    !id.contains("com.apple") {
                    icons.append(id)
                }
                if let dic = item as? [String: Any] {
                    let iconsTemp = getAllAppIds(from: dic)
                    icons.append(contentsOf: iconsTemp)
                }
            })
        }
        return icons
    }
}
