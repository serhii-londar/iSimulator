//
//  Application.swift
//  iSimulator
//
//  Created by 靳朋 on 2017/8/23.
//  Copyright © 2017年 niels.jin. All rights reserved.
//

import Cocoa

private let appOriginImage = #imageLiteral(resourceName: "default_ios_app_icon").appIcon(
  h: 512, scale: 1)
private let appImage = #imageLiteral(resourceName: "default_ios_app_icon").appIcon()

class Application {
  let bundleID: String
  let bundleDirUrl: URL  //.app文件所在目录URL
  let sandboxDirUrl: URL  //沙盒文件目录URL
  let appUrl: URL  //.app 的url
  let bundleDisplayName: String
  let bundleShortVersion: String
  let bundleVersion: String
  let image: NSImage
  let originImage: NSImage
  weak var device: Device!
  private(set) var linkURL: URL?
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

  var totalSize: UInt64 {
    if let cached = cachedTotalSize {
      return cached
    }
    let fm = FileManager.default
    let total = fm.directorySize(at: sandboxDirUrl) + fm.directorySize(at: bundleDirUrl)
    cachedTotalSize = total
    return total
  }

  var formattedTotalSize: String {
    return ByteCountFormatter.string(fromByteCount: Int64(totalSize), countStyle: .file)
  }

  var attributeStr: NSMutableAttributedString {
    return attributedTitle(totalSize: cachedTotalSize)
  }

  func attributedTitle(totalSize: UInt64?) -> NSMutableAttributedString {
    let name = "\(self.bundleDisplayName) - \(self.bundleShortVersion)(\(self.bundleVersion))"
    let sizeSuffix: String
    if let totalSize = totalSize {
      let formatted = ByteCountFormatter.string(fromByteCount: Int64(totalSize), countStyle: .file)
      sizeSuffix = "  (\(formatted))"
    } else {
      sizeSuffix = ""
    }
    let other = "\n\(self.bundleID)"
    let att = NSMutableAttributedString(string: name + sizeSuffix + other)
    att.addAttributes(
      [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 13)],
      range: NSRange(location: 0, length: name.count))
    if !sizeSuffix.isEmpty {
      att.addAttributes(
        [
          NSAttributedString.Key.font: NSFont.menuFont(ofSize: 11),
          NSAttributedString.Key.foregroundColor: NSColor.secondaryLabelColor,
        ], range: NSRange(location: name.count, length: sizeSuffix.count))
    }
    att.addAttributes(
      [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 11)],
      range: NSRange(location: name.count + sizeSuffix.count, length: other.count))
    return att
  }

  init?(bundleID: String, bundleDirUrl: URL, sandboxDirUrl: URL) {
    self.bundleID = bundleID
    self.bundleDirUrl = bundleDirUrl
    self.sandboxDirUrl = sandboxDirUrl

    guard
      let contents = try? FileManager.default.contentsOfDirectory(
        at: bundleDirUrl, includingPropertiesForKeys: nil,
        options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles])
    else {
      return nil
    }

    var appURLTemp: URL?
    for url in contents {
      if url.pathExtension == "app" {
        appURLTemp = url
        break
      }
    }
    guard let appURL = appURLTemp else { return nil }
    self.appUrl = appURL

    let appInfoURL = appURL.appendingPathComponent("Info.plist")
    guard let appInfoDict = NSDictionary(contentsOf: appInfoURL),
      let aBundleID = appInfoDict["CFBundleIdentifier"] as? String,
      let aBundleDisplayName = (appInfoDict["CFBundleDisplayName"] as? String)
        ?? (appInfoDict["CFBundleName"] as? String),
      aBundleID == bundleID
    else {
      return nil
    }
    bundleDisplayName = aBundleDisplayName

    let aBundleShortVersion = appInfoDict["CFBundleShortVersionString"] as? String ?? "NULL"
    let aBundleVersion = appInfoDict["CFBundleVersion"] as? String ?? "NULL"
    bundleShortVersion = aBundleShortVersion
    bundleVersion = aBundleVersion

    let iconCandidates = Application.iconCandidates(from: appInfoDict)
    if let im = iconCandidates.lazy.compactMap({ Application.loadIconImage(named: $0, in: appURL) })
      .first
    {
      originImage = im.appIcon(h: 512, scale: 1)
      image = im.appIcon()
    } else {
      originImage = appOriginImage
      image = appImage
    }
  }

  private static func iconCandidates(from infoDict: NSDictionary) -> [String] {
    var candidates: [String] = []
    let bundleIconsKeys = ["CFBundleIcons", "CFBundleIcons~ipad"]
    for iconsKey in bundleIconsKeys {
      if let iconsDict = infoDict[iconsKey] as? NSDictionary,
        let primaryIcon = iconsDict["CFBundlePrimaryIcon"] as? NSDictionary
      {
        if let files = primaryIcon["CFBundleIconFiles"] as? [String] {
          candidates.append(contentsOf: files.reversed())
        }
        if let iconName = primaryIcon["CFBundleIconName"] as? String {
          candidates.append(iconName)
        }
      }
    }
    if let topLevelFiles = infoDict["CFBundleIconFiles"] as? [String] {
      candidates.append(contentsOf: topLevelFiles.reversed())
    }
    if let iconFile = infoDict["CFBundleIconFile"] as? String {
      candidates.append(iconFile)
    }
    candidates.append(contentsOf: ["AppIcon", "Icon.png"])
    return candidates
  }

  private static func loadIconImage(named iconName: String, in appURL: URL) -> NSImage? {
    let baseName = (iconName as NSString).deletingPathExtension
    let fm = FileManager.default
    let candidates = [
      "\(baseName)@2x.png",
      "\(baseName)@3x.png",
      "\(baseName).png",
      iconName,
    ]
    for candidate in candidates {
      let url = appURL.appendingPathComponent(candidate)
      if fm.fileExists(atPath: url.path), let img = NSImage(contentsOf: url), img.isValid {
        return img
      }
    }
    if let contents = try? fm.contentsOfDirectory(
      at: appURL, includingPropertiesForKeys: nil,
      options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles])
    {
      let matching = contents.filter {
        $0.pathExtension.lowercased() == "png" && $0.lastPathComponent.hasPrefix(baseName)
      }
      if let match = matching.first(where: { $0.lastPathComponent.contains("@2x") })
        ?? matching.first,
        let img = NSImage(contentsOf: match), img.isValid
      {
        return img
      }
    }
    return nil
  }
}

// MARK: - Application Action
extension Application {

  @discardableResult
  func launch() throws -> Bool {
    if device.state == .shutdown {
      try device.boot()
    }
    let result = shellResult("/usr/bin/xcrun", arguments: "simctl", "launch", device.udid, bundleID)
    if result.status != 0 {
      throw Device.simctlError(result, fallback: "Failed to launch \(bundleDisplayName)")
    }
    return true
  }

  @discardableResult
  func terminate() throws -> Bool {
    let result = shellResult(
      "/usr/bin/xcrun", arguments: "simctl", "terminate", device.udid, bundleID)
    if result.status != 0 {
      throw Device.simctlError(result, fallback: "Failed to terminate \(bundleDisplayName)")
    }
    return true
  }

  func uninstall() {
    if device.state == .booted {
      _ = try? self.terminate()
    }
    _ = shell("/usr/bin/xcrun", arguments: "simctl", "uninstall", device.udid, bundleID)
    let fm = FileManager.default
    if fm.fileExists(atPath: bundleDirUrl.path) {
      try? fm.removeItem(at: bundleDirUrl)
    }
    if fm.fileExists(atPath: sandboxDirUrl.path) {
      try? fm.removeItem(at: sandboxDirUrl)
    }
    if let linkURL = linkURL, fm.fileExists(atPath: linkURL.path) {
      try? fm.removeItem(at: linkURL)
    }
  }

  func resetContent(includeHidden: Bool = false) {
    let options: FileManager.DirectoryEnumerationOptions =
      includeHidden
      ? [] : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
    let contents = try? FileManager.default.contentsOfDirectory(
      at: sandboxDirUrl, includingPropertiesForKeys: [], options: options)
    contents?.forEach({ (url) in
      try? FileManager.default.removeItem(at: url)
    })
  }

  @discardableResult
  func sendPushNotification(payloadURL: URL) throws -> Bool {
    if device.state == .shutdown {
      try device.boot()
    }
    let result = shellResult(
      "/usr/bin/xcrun", arguments: "simctl", "push", device.udid, bundleID, payloadURL.path)
    if result.status != 0 {
      throw Device.simctlError(result, fallback: "Failed to send push notification")
    }
    return true
  }

  // MARK: - Sandbox Snapshots
  var snapshotsDirectoryURL: URL {
    let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first!
    let dir = appSupport.appendingPathComponent("iSimulator/Snapshots").appendingPathComponent(
      bundleID)
    try? FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: nil)
    return dir
  }

  func validatedSnapshotURL(named name: String) -> URL? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      trimmed != ".",
      trimmed != "..",
      !trimmed.contains("/"),
      !trimmed.contains("\\"),
      !trimmed.contains("\0")
    else {
      return nil
    }
    let baseDir = snapshotsDirectoryURL.standardizedFileURL
    let candidate = baseDir.appendingPathComponent(trimmed).standardizedFileURL
    guard candidate.path.hasPrefix(baseDir.path + "/") else {
      return nil
    }
    return candidate
  }

  func listSnapshots() -> [String] {
    let contents =
      (try? FileManager.default.contentsOfDirectory(
        at: snapshotsDirectoryURL, includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles])) ?? []
    return contents.map { $0.lastPathComponent }.sorted()
  }

  @discardableResult
  func saveSnapshot(named name: String) -> Bool {
    guard let snapshotURL = validatedSnapshotURL(named: name) else { return false }
    if FileManager.default.fileExists(atPath: snapshotURL.path) {
      try? FileManager.default.removeItem(at: snapshotURL)
    }
    do {
      try FileManager.default.copyItem(at: sandboxDirUrl, to: snapshotURL)
      return true
    } catch {
      return false
    }
  }

  @discardableResult
  func restoreSnapshot(named name: String) -> Bool {
    guard let snapshotURL = validatedSnapshotURL(named: name),
      FileManager.default.fileExists(atPath: snapshotURL.path)
    else { return false }

    if device.state == .booted {
      _ = try? terminate()
    }
    resetContent(includeHidden: true)

    let contents =
      (try? FileManager.default.contentsOfDirectory(
        at: snapshotURL, includingPropertiesForKeys: nil, options: [])) ?? []
    var allSucceeded = true
    contents.forEach { itemURL in
      let destURL = sandboxDirUrl.appendingPathComponent(itemURL.lastPathComponent)
      do {
        try FileManager.default.copyItem(at: itemURL, to: destURL)
      } catch {
        allSucceeded = false
      }
    }
    return allSucceeded
  }

  func deleteSnapshot(named name: String) {
    guard let snapshotURL = validatedSnapshotURL(named: name) else { return }
    try? FileManager.default.removeItem(at: snapshotURL)
  }

  // MARK: - Privacy & Permissions
  enum PrivacyService: String, CaseIterable {
    case all = "all"
    case camera = "camera"
    case photos = "photos"
    case contacts = "contacts"
    case microphone = "microphone"
    case location = "location"
    case calendar = "calendar"
    case reminders = "reminders"

    var displayName: String {
      switch self {
      case .all: return "All Permissions"
      case .camera: return "Camera"
      case .photos: return "Photos"
      case .contacts: return "Contacts"
      case .microphone: return "Microphone"
      case .location: return "Location"
      case .calendar: return "Calendar"
      case .reminders: return "Reminders"
      }
    }
  }

  enum PrivacyAction: String {
    case grant
    case deny
    case reset

    var displayName: String {
      switch self {
      case .grant: return "Grant"
      case .deny: return "Deny"
      case .reset: return "Reset"
      }
    }
  }

  @discardableResult
  func setPrivacy(service: PrivacyService, action: PrivacyAction) throws -> Bool {
    let result = shellResult(
      "/usr/bin/xcrun", arguments: "simctl", "privacy", device.udid, action.rawValue,
      service.rawValue, bundleID)
    if result.status != 0 {
      throw Device.simctlError(result, fallback: "Failed to update privacy permission")
    }
    return true
  }

  func size(_ closure: @escaping (_ sandboxSize: UInt64, _ bundleSize: UInt64) -> Void) {
    DispatchQueue.global(qos: .utility).async {
      let fm = FileManager.default
      let sandboxSize = fm.directorySize(at: self.sandboxDirUrl)
      let bundleSize = fm.directorySize(at: self.bundleDirUrl)
      self.cachedTotalSize = sandboxSize + bundleSize
      DispatchQueue.main.async {
        closure(sandboxSize, bundleSize)
      }
    }
  }
}

// MARK: - 虚拟文件夹创建/删除
extension Application {

  func createLinkDir() {
    guard self.linkURL == nil else {
      return
    }
    var url = RootLink.url
    url.appendPathComponent(self.device.runtime.name)
    let duplicateDeviceNames = self.device.runtime.devices.map { $0.name }.divideDuplicates()
      .duplicates
    if duplicateDeviceNames.contains(self.device.name) {
      url.appendPathComponent("\(self.device.name)_\(self.device.udid)")
    } else {
      url.appendPathComponent(device.name)
    }
    let duplicateAppNames = device.applications.map { $0.bundleDisplayName }.divideDuplicates()
      .duplicates
    if duplicateAppNames.contains(self.bundleDisplayName) {
      url.appendPathComponent("\(self.bundleDisplayName)_\(self.bundleID)")
    } else {
      url.appendPathComponent(self.bundleDisplayName)
    }
    do {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      self.linkURL = url
    } catch {
      return
    }
    let bundleURL = url.appendingPathComponent("Bundle")
    let sandboxURL = url.appendingPathComponent("Sandbox")
    FileManager.default.createOrUpdateSymbolicLink(
      at: bundleURL, withDestinationURL: self.bundleDirUrl)
    FileManager.default.createOrUpdateSymbolicLink(
      at: sandboxURL, withDestinationURL: self.sandboxDirUrl)
    /*
     ❌❌
     options:0 or excludeQuickDrawElementsIconCreationOption会造成内存飙升，内存泄漏
     options:exclude10_4ElementsIconCreationOption 无上述问题，但是显示效果不太好
     https://apple.stackexchange.com/questions/6901/how-can-i-change-a-file-or-folder-icon-using-the-terminal
     http://codefromabove.com/2015/03/programmatically-adding-an-icon-to-a-folder-or-file/
     */
    NSWorkspace.shared.setIcon(self.originImage, forFile: url.path, options: [])
  }

  /*
   如上原因：Apple Watch模拟器调试安装App的时候，新的APP和以前的APP UDID不同，但是虚拟文件却一样。
   因为新的APP安装的时候，会更新虚拟文件
   所以，remove的时候，做进一步的判断，防止remove掉新的APP虚拟文件。
   */
  func removeLinkDir() {
    guard let url = self.linkURL else {
      return
    }
    let bundleURL = url.appendingPathComponent("Bundle")
    if let destinationUrlPath = try? FileManager.default.destinationOfSymbolicLink(
      atPath: bundleURL.path),
      FileManager.default.fileExists(atPath: destinationUrlPath)
    {
      return
    }
    try? FileManager.default.removeItem(at: url)
  }
}
