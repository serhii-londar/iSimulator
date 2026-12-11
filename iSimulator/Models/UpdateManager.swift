//
//  UpdateManager.swift
//  iSimulator
//

import Cocoa

final class UpdateManager: NSObject {
  static let shared = UpdateManager()

  private let repository = "serhii-londar/iSimulator"
  private let autoUpdateKey = "iSimulator.autoUpdateEnabled"
  private let skippedVersionKey = "iSimulator.skippedVersion"
  private let lastCheckDateKey = "iSimulator.lastUpdateCheckDate"
  private let checkInterval: TimeInterval = 60 * 60 * 24  // 24 hours

  private var checkTimer: Timer?
  private var isChecking = false
  private var downloadTask: URLSessionDownloadTask?
  private var progressObservation: NSKeyValueObservation?
  private var progressWindowController: UpdateProgressWindowController?

  var isAutoUpdateEnabled: Bool {
    get {
      if UserDefaults.standard.object(forKey: autoUpdateKey) == nil {
        return true
      }
      return UserDefaults.standard.bool(forKey: autoUpdateKey)
    }
    set {
      UserDefaults.standard.set(newValue, forKey: autoUpdateKey)
      if newValue {
        schedulePeriodicChecks()
      } else {
        checkTimer?.invalidate()
        checkTimer = nil
      }
    }
  }

  private var skippedVersion: String? {
    get { UserDefaults.standard.string(forKey: skippedVersionKey) }
    set { UserDefaults.standard.set(newValue, forKey: skippedVersionKey) }
  }

  private var lastCheckDate: Date? {
    get { UserDefaults.standard.object(forKey: lastCheckDateKey) as? Date }
    set { UserDefaults.standard.set(newValue, forKey: lastCheckDateKey) }
  }

  var currentVersion: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
  }

  private override init() {
    super.init()
  }

  func startAutomaticChecks() {
    guard isAutoUpdateEnabled else { return }
    schedulePeriodicChecks()

    let shouldCheckNow: Bool
    if let lastCheck = lastCheckDate {
      shouldCheckNow = Date().timeIntervalSince(lastCheck) >= checkInterval
    } else {
      shouldCheckNow = true
    }

    if shouldCheckNow {
      DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
        guard let self = self, self.isAutoUpdateEnabled else { return }
        self.checkForUpdates(manual: false)
      }
    }
  }

  private func schedulePeriodicChecks() {
    checkTimer?.invalidate()
    checkTimer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) {
      [weak self] _ in
      guard let self = self, self.isAutoUpdateEnabled else { return }
      self.checkForUpdates(manual: false)
    }
  }

  func checkForUpdates(manual: Bool) {
    guard !isChecking else {
      if manual {
        ToastManager.shared.showToast(
          message: "Already checking for updates...", iconName: "arrow.triangle.2.circlepath")
      }
      return
    }

    guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
      return
    }

    isChecking = true
    var request = URLRequest(url: url)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("iSimulator/\(currentVersion)", forHTTPHeaderField: "User-Agent")
    request.timeoutInterval = 15

    URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
      guard let self = self else { return }
      defer {
        DispatchQueue.main.async {
          self.isChecking = false
        }
      }

      if let error = error {
        if manual {
          DispatchQueue.main.async {
            self.presentErrorAlert(
              message: "Failed to check for updates.",
              details: error.localizedDescription)
          }
        }
        return
      }

      if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
        if manual {
          DispatchQueue.main.async {
            self.presentErrorAlert(
              message: "Failed to check for updates.",
              details: "GitHub API returned status code \(httpResponse.statusCode).")
          }
        }
        return
      }

      guard let data = data else { return }

      do {
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        DispatchQueue.main.async {
          self.lastCheckDate = Date()
          self.handleRelease(release, manual: manual)
        }
      } catch {
        if manual {
          DispatchQueue.main.async {
            self.presentErrorAlert(
              message: "Failed to parse update information.",
              details: error.localizedDescription)
          }
        }
      }
    }.resume()
  }

  private func handleRelease(_ release: GitHubRelease, manual: Bool) {
    let latestVersion = normalizedVersion(release.tagName)
    let installedVersion = normalizedVersion(currentVersion)

    guard isVersion(latestVersion, newerThan: installedVersion) else {
      if manual {
        let alert = NSAlert()
        alert.messageText = "You're up to date!"
        alert.informativeText = "iSimulator \(installedVersion) is currently the newest version available."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
      }
      return
    }

    if !manual && skippedVersion == latestVersion {
      return
    }

    presentUpdateAvailableAlert(release: release, latestVersion: latestVersion)
  }

  private func presentUpdateAvailableAlert(release: GitHubRelease, latestVersion: String) {
    let zipAsset = release.assets.first { $0.name.lowercased().hasSuffix(".zip") }

    let alert = NSAlert()
    alert.messageText = "A new version of iSimulator is available!"

    var infoText = "iSimulator \(latestVersion) is now available (you have \(normalizedVersion(currentVersion)))."
    if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
      let maxLength = 600
      let notes = body.count > maxLength ? String(body.prefix(maxLength)) + "..." : body
      infoText += "\n\nRelease Notes:\n\(notes)"
    }
    alert.informativeText = infoText
    alert.alertStyle = .informational

    if zipAsset != nil {
      alert.addButton(withTitle: "Install Update")
    } else {
      alert.addButton(withTitle: "Download...")
    }
    alert.addButton(withTitle: "Later")
    alert.addButton(withTitle: "Skip This Version")

    NSApp.activate(ignoringOtherApps: true)
    let response = alert.runModal()

    switch response {
    case .alertFirstButtonReturn:
      if let asset = zipAsset, let downloadURL = URL(string: asset.browserDownloadUrl) {
        downloadAndInstall(from: downloadURL, version: latestVersion)
      } else if let releaseURL = URL(string: release.htmlUrl) {
        NSWorkspace.shared.open(releaseURL)
      }
    case .alertThirdButtonReturn:
      skippedVersion = latestVersion
    default:
      break
    }
  }

  private func downloadAndInstall(from url: URL, version: String) {
    let progressVC = UpdateProgressWindowController(version: version) { [weak self] in
      self?.downloadTask?.cancel()
      self?.downloadTask = nil
      self?.progressObservation?.invalidate()
      self?.progressObservation = nil
      self?.progressWindowController?.close()
      self?.progressWindowController = nil
    }
    progressWindowController = progressVC
    progressVC.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)

    let task = URLSession.shared.downloadTask(with: url) { [weak self] tempFileURL, response, error in
      guard let self = self else { return }
      DispatchQueue.main.async {
        self.progressObservation?.invalidate()
        self.progressObservation = nil
      }

      if let error = error as NSError?, error.code == NSURLErrorCancelled {
        return
      }

      if let error = error {
        DispatchQueue.main.async {
          self.progressWindowController?.close()
          self.progressWindowController = nil
          self.presentErrorAlert(
            message: "Failed to download update.",
            details: error.localizedDescription)
        }
        return
      }

      if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
        DispatchQueue.main.async {
          self.progressWindowController?.close()
          self.progressWindowController = nil
          self.presentErrorAlert(
            message: "Failed to download update.",
            details: "Server returned status code \(httpResponse.statusCode).")
        }
        return
      }

      guard let tempFileURL = tempFileURL else {
        DispatchQueue.main.async {
          self.progressWindowController?.close()
          self.progressWindowController = nil
          self.presentErrorAlert(
            message: "Failed to download update.",
            details: "No downloaded file was received.")
        }
        return
      }

      DispatchQueue.main.async {
        self.progressWindowController?.setInstallingState()
      }

      self.installDownloadedArchive(at: tempFileURL)
    }

    progressObservation = task.progress.observe(\.fractionCompleted, options: [.new]) {
      [weak self] progress, _ in
      DispatchQueue.main.async {
        self?.progressWindowController?.updateProgress(progress.fractionCompleted)
      }
    }

    downloadTask = task
    task.resume()
  }

  private func installDownloadedArchive(at zipURL: URL) {
    let fileManager = FileManager.default
    let workDir = fileManager.temporaryDirectory.appendingPathComponent(
      "iSimulator-update-\(UUID().uuidString)")
    let copiedZipURL = workDir.appendingPathComponent("update.zip")
    let extractDir = workDir.appendingPathComponent("extracted")

    do {
      try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)
      try fileManager.copyItem(at: zipURL, to: copiedZipURL)
    } catch {
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        self.presentErrorAlert(
          message: "Failed to prepare update.",
          details: error.localizedDescription)
      }
      return
    }

    let extractResult = shellResult(
      "/usr/bin/ditto", arguments: "-xk", copiedZipURL.path, extractDir.path)
    guard extractResult.status == 0 else {
      try? fileManager.removeItem(at: workDir)
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        self.presentErrorAlert(
          message: "Failed to extract update archive.",
          details: extractResult.err)
      }
      return
    }

    guard let newAppURL = findAppBundle(in: extractDir) else {
      try? fileManager.removeItem(at: workDir)
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        self.presentErrorAlert(
          message: "Invalid update archive.",
          details: "Could not find iSimulator.app in the downloaded archive.")
      }
      return
    }

    if let currentBundleID = Bundle.main.bundleIdentifier,
      let newBundleID = Bundle(url: newAppURL)?.bundleIdentifier,
      currentBundleID != newBundleID
    {
      try? fileManager.removeItem(at: workDir)
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        self.presentErrorAlert(
          message: "Invalid update bundle.",
          details: "Bundle identifier mismatch (\(newBundleID)).")
      }
      return
    }

    let currentAppURL = Bundle.main.bundleURL
    let parentDir = currentAppURL.deletingLastPathComponent()

    guard fileManager.isWritableFile(atPath: parentDir.path) else {
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        let alert = NSAlert()
        alert.messageText = "Cannot Replace App Automatically"
        alert.informativeText =
          "iSimulator is located in a read-only or protected folder (\(parentDir.path)). The downloaded update will be revealed in Finder so you can move it to Applications manually."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reveal in Finder")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
          NSWorkspace.shared.activateFileViewerSelecting([newAppURL])
        }
      }
      return
    }

    relaunchWithReplacement(newAppURL: newAppURL, currentAppURL: currentAppURL, workDir: workDir)
  }

  private func findAppBundle(in directory: URL) -> URL? {
    let fileManager = FileManager.default
    guard
      let enumerator = fileManager.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return nil
    }

    for case let itemURL as URL in enumerator {
      if itemURL.pathExtension == "app" {
        enumerator.skipDescendants()
        return itemURL
      }
    }
    return nil
  }

  private func relaunchWithReplacement(newAppURL: URL, currentAppURL: URL, workDir: URL) {
    let pid = ProcessInfo.processInfo.processIdentifier
    let scriptURL = workDir.appendingPathComponent("relaunch.sh")
    let escapedTarget = shellQuoted(currentAppURL.path)
    let escapedBackup = shellQuoted(workDir.appendingPathComponent("backup.app").path)
    let escapedNewApp = shellQuoted(newAppURL.path)
    let escapedWorkDir = shellQuoted(workDir.path)

    let script = """
      #!/bin/sh
      while kill -0 \(pid) 2>/dev/null; do
        sleep 0.1
      done
      if [ -e \(escapedTarget) ]; then
        mv \(escapedTarget) \(escapedBackup) || exit 1
      fi
      if mv \(escapedNewApp) \(escapedTarget); then
        rm -rf \(escapedBackup)
        open -n \(escapedTarget)
        rm -rf \(escapedWorkDir)
      else
        if [ -e \(escapedBackup) ]; then
          mv \(escapedBackup) \(escapedTarget)
        fi
        rm -rf \(escapedWorkDir)
        exit 1
      fi
      """

    do {
      try script.write(to: scriptURL, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = [scriptURL.path]
      try process.run()

      DispatchQueue.main.async {
        NSApp.terminate(nil)
      }
    } catch {
      try? FileManager.default.removeItem(at: workDir)
      DispatchQueue.main.async {
        self.progressWindowController?.close()
        self.progressWindowController = nil
        self.presentErrorAlert(
          message: "Failed to install update.",
          details: error.localizedDescription)
      }
    }
  }

  private func shellQuoted(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private func presentErrorAlert(message: String, details: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = details
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Open Releases Page")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertSecondButtonReturn,
      let url = URL(string: "https://github.com/\(repository)/releases")
    {
      NSWorkspace.shared.open(url)
    }
  }

  private func normalizedVersion(_ version: String) -> String {
    var trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
      trimmed.removeFirst()
    }
    return trimmed
  }

  private func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
    let lhsComponents = lhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    let rhsComponents = rhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    let count = max(lhsComponents.count, rhsComponents.count)

    for index in 0..<count {
      let left = index < lhsComponents.count ? lhsComponents[index] : 0
      let right = index < rhsComponents.count ? rhsComponents[index] : 0
      if left != right {
        return left > right
      }
    }
    return false
  }
}

private struct GitHubRelease: Decodable {
  let tagName: String
  let name: String?
  let body: String?
  let htmlUrl: String
  let assets: [Asset]

  enum CodingKeys: String, CodingKey {
    case tagName = "tag_name"
    case name
    case body
    case htmlUrl = "html_url"
    case assets
  }

  struct Asset: Decodable {
    let name: String
    let browserDownloadUrl: String
    let size: Int

    enum CodingKeys: String, CodingKey {
      case name
      case browserDownloadUrl = "browser_download_url"
      case size
    }
  }
}

private final class UpdateProgressWindowController: NSWindowController {
  private let statusLabel = NSTextField(labelWithString: "")
  private let progressIndicator = NSProgressIndicator()
  private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
  private let onCancel: () -> Void

  init(version: String, onCancel: @escaping () -> Void) {
    self.onCancel = onCancel
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Updating iSimulator"
    window.center()
    window.isReleasedWhenClosed = false
    super.init(window: window)

    setupUI(version: version)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupUI(version: String) {
    guard let contentView = window?.contentView else { return }

    statusLabel.stringValue = "Downloading iSimulator \(version)..."
    statusLabel.font = NSFont.systemFont(ofSize: 13)
    statusLabel.translatesAutoresizingMaskIntoConstraints = false

    progressIndicator.isIndeterminate = false
    progressIndicator.minValue = 0
    progressIndicator.maxValue = 1
    progressIndicator.doubleValue = 0
    progressIndicator.style = .bar
    progressIndicator.translatesAutoresizingMaskIntoConstraints = false

    cancelButton.bezelStyle = .rounded
    cancelButton.target = self
    cancelButton.action = #selector(cancelTapped)
    cancelButton.translatesAutoresizingMaskIntoConstraints = false

    contentView.addSubview(statusLabel)
    contentView.addSubview(progressIndicator)
    contentView.addSubview(cancelButton)

    NSLayoutConstraint.activate([
      statusLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
      statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

      progressIndicator.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
      progressIndicator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      progressIndicator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

      cancelButton.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: 14),
      cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
      cancelButton.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -16),
    ])
  }

  func updateProgress(_ fraction: Double) {
    progressIndicator.isIndeterminate = false
    progressIndicator.doubleValue = fraction
  }

  func setInstallingState() {
    statusLabel.stringValue = "Installing update and relaunching..."
    progressIndicator.isIndeterminate = true
    progressIndicator.startAnimation(nil)
    cancelButton.isEnabled = false
  }

  @objc private func cancelTapped() {
    onCancel()
  }
}
