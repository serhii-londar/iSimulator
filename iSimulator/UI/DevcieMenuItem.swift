//
//  DevcieMenuItem.swift
//  iSimulator
//
//  Created by 靳朋 on 2017/11/10.
//  Copyright © 2017年 niels.jin. All rights reserved.
//

import Cocoa
import UniformTypeIdentifiers

class DeviceMenuItem: NSMenuItem, NSMenuDelegate {
  let device: Device
  let hasApps: Bool
  private var isSubmenuPopulated = false

  init(_ device: Device) {
    self.device = device
    hasApps = !device.applications.isEmpty
    super.init(title: device.name, action: nil, keyEquivalent: "")
    updateTitle(sizeText: device.fastFormattedSize)
    self.onStateImage = NSImage.init(named: NSImage.statusAvailableName)
    self.offStateImage = nil
    self.state = device.state == .shutdown ? .off : .on
    let sub = NSMenu()
    sub.delegate = self
    self.submenu = sub
  }

  private func updateTitle(sizeText: String) {
    let sizeSuffix = "  (\(sizeText))"
    let attributedTitle = NSMutableAttributedString(string: device.name + sizeSuffix)
    attributedTitle.addAttributes(
      [
        .font: NSFont.menuFont(ofSize: 0)
      ], range: NSRange(location: 0, length: device.name.count))
    attributedTitle.addAttributes(
      [
        .font: NSFont.menuFont(ofSize: 11),
        .foregroundColor: NSColor.secondaryLabelColor,
      ], range: NSRange(location: device.name.count, length: sizeSuffix.count))
    self.attributedTitle = attributedTitle
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    guard !isSubmenuPopulated else { return }
    isSubmenuPopulated = true

    let storageHeader = NSMenuItem(title: "Storage", action: nil, keyEquivalent: "")
    storageHeader.isEnabled = false
    menu.addItem(storageHeader)
    let totalSizeItem = NSMenuItem(
      title: "Simulator Size: \(device.fastFormattedSize)", action: nil, keyEquivalent: "")
    totalSizeItem.indentationLevel = 1
    menu.addItem(totalSizeItem)
    let dataSizeItem = NSMenuItem(
      title: "Data Size: \(device.fastFormattedDataSize)", action: nil, keyEquivalent: "")
    dataSizeItem.indentationLevel = 1
    menu.addItem(dataSizeItem)
    menu.addItem(NSMenuItem.separator())
    if !device.applications.isEmpty {
      let appHeader = NSMenuItem.init(title: "Application", action: nil, keyEquivalent: "")
      appHeader.isEnabled = false
      menu.addItem(appHeader)
      device.applications.forEach({ (app) in
        let appItem = AppMenuItem(app)
        menu.addItem(appItem)
        appItem.refreshSizeAsync()
      })
      menu.addItem(NSMenuItem.separator())
    }
    let deviceActionItems = createDeviceActionItems(device)
    deviceActionItems.forEach({ (item) in
      menu.addItem(item)
    })
    if !device.pairs.isEmpty {
      menu.addItem(NSMenuItem.separator())
      pairActionItems(device).forEach({ (item) in
        menu.addItem(item)
      })
    }

    DispatchQueue.global(qos: .utility).async { [weak self] in
      guard let self = self else { return }
      let formattedTotal = self.device.formattedTotalSize
      let formattedData = self.device.formattedDataSize
      DispatchQueue.main.async {
        totalSizeItem.title = "Simulator Size: \(formattedTotal)"
        dataSizeItem.title = "Data Size: \(formattedData)"
        self.updateTitle(sizeText: formattedTotal)
      }
    }
  }

  required init(coder decoder: NSCoder) {
    fatalError("init(cowder:) has not been implemented")
  }

}

private func createDeviceActionItems(_ device: Device) -> [NSMenuItem] {
  let actionTypes: [DeviceActionable.Type] = [
    DevicePinAction.self,
    DeviceStateAction.self,
    DeviceScreenshotAction.self,
    DeviceCopyUDIDAction.self,
    DeviceUnpairAction.self,
    DeviceEraseAction.self,
    DeviceDeleteAction.self,
  ]
  let actions = actionTypes.map { $0.init(device) }.filter { $0.isAvailable }
  var items = actions.map { (action) -> NSMenuItem in
    let item = NSMenuItem.init(
      title: action.title, action: #selector(DeviceStateAction.perform), keyEquivalent: "")
    item.indentationLevel = 1
    item.target = action as AnyObject
    item.image = action.icon
    item.representedObject = action
    return item
  }

  let openUrlAction = DeviceOpenURLAction(device)
  let openUrlItem = NSMenuItem(
    title: openUrlAction.title, action: #selector(DeviceOpenURLAction.perform), keyEquivalent: "")
  openUrlItem.indentationLevel = 1
  openUrlItem.target = openUrlAction as AnyObject
  openUrlItem.representedObject = openUrlAction
  items.insert(openUrlItem, at: 1)

  let certificatesItem = NSMenuItem(title: "Certificates", action: nil, keyEquivalent: "")
  certificatesItem.indentationLevel = 1
  if #available(macOS 11.0, *) {
    certificatesItem.image = NSImage(
      systemSymbolName: "checkmark.shield", accessibilityDescription: nil)
  }
  let certificatesSubmenu = NSMenu()

  let addRootCertAction = DeviceCertificateAction(device: device, isRoot: true)
  let addRootCertItem = NSMenuItem(
    title: addRootCertAction.title, action: #selector(DeviceCertificateAction.perform),
    keyEquivalent: "")
  addRootCertItem.target = addRootCertAction as AnyObject
  addRootCertItem.representedObject = addRootCertAction
  certificatesSubmenu.addItem(addRootCertItem)

  let addCertAction = DeviceCertificateAction(device: device, isRoot: false)
  let addCertItem = NSMenuItem(
    title: addCertAction.title, action: #selector(DeviceCertificateAction.perform),
    keyEquivalent: "")
  addCertItem.target = addCertAction as AnyObject
  addCertItem.representedObject = addCertAction
  certificatesSubmenu.addItem(addCertItem)

  certificatesSubmenu.addItem(NSMenuItem.separator())

  let resetKeychainAction = DeviceResetKeychainAction(device)
  let resetKeychainItem = NSMenuItem(
    title: resetKeychainAction.title, action: #selector(DeviceResetKeychainAction.perform),
    keyEquivalent: "")
  resetKeychainItem.target = resetKeychainAction as AnyObject
  resetKeychainItem.representedObject = resetKeychainAction
  certificatesSubmenu.addItem(resetKeychainItem)

  certificatesSubmenu.addItem(NSMenuItem.separator())

  let installedHeader = NSMenuItem(
    title: "Installed Root Certificates", action: nil, keyEquivalent: "")
  installedHeader.isEnabled = false
  certificatesSubmenu.addItem(installedHeader)

  let installedCerts = device.installedRootCertificates()
  if installedCerts.isEmpty {
    let emptyItem = NSMenuItem(title: "None", action: nil, keyEquivalent: "")
    emptyItem.isEnabled = false
    emptyItem.indentationLevel = 1
    certificatesSubmenu.addItem(emptyItem)
  } else {
    for cert in installedCerts {
      let detailAction = DeviceCertificateDetailAction(device: device, certificate: cert)
      let certItem = NSMenuItem(
        title: detailAction.title, action: #selector(DeviceCertificateDetailAction.perform),
        keyEquivalent: "")
      certItem.indentationLevel = 1
      certItem.target = detailAction as AnyObject
      certItem.representedObject = detailAction
      certItem.image = detailAction.icon
      certificatesSubmenu.addItem(certItem)
    }
  }

  certificatesItem.submenu = certificatesSubmenu
  items.insert(certificatesItem, at: 2)

  if device.state == .booted {
    let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
    appearanceItem.indentationLevel = 1
    let appearanceSubmenu = NSMenu()

    let lightAction = DeviceAppearanceAction(device: device, appearance: .light)
    let lightItem = NSMenuItem(
      title: lightAction.title, action: #selector(DeviceAppearanceAction.perform), keyEquivalent: ""
    )
    lightItem.target = lightAction as AnyObject
    lightItem.representedObject = lightAction
    appearanceSubmenu.addItem(lightItem)

    let darkAction = DeviceAppearanceAction(device: device, appearance: .dark)
    let darkItem = NSMenuItem(
      title: darkAction.title, action: #selector(DeviceAppearanceAction.perform), keyEquivalent: "")
    darkItem.target = darkAction as AnyObject
    darkItem.representedObject = darkAction
    appearanceSubmenu.addItem(darkItem)

    appearanceItem.submenu = appearanceSubmenu
    items.insert(appearanceItem, at: 2)

    let statusBarItem = NSMenuItem(title: "Status Bar", action: nil, keyEquivalent: "")
    statusBarItem.indentationLevel = 1
    let statusBarSubmenu = NSMenu()

    let setStatusAction = DeviceStatusBarAction(device: device, isOverride: true)
    let setStatusItem = NSMenuItem(
      title: setStatusAction.title, action: #selector(DeviceStatusBarAction.perform),
      keyEquivalent: "")
    setStatusItem.target = setStatusAction as AnyObject
    setStatusItem.representedObject = setStatusAction
    statusBarSubmenu.addItem(setStatusItem)

    let clearStatusAction = DeviceStatusBarAction(device: device, isOverride: false)
    let clearStatusItem = NSMenuItem(
      title: clearStatusAction.title, action: #selector(DeviceStatusBarAction.perform),
      keyEquivalent: "")
    clearStatusItem.target = clearStatusAction as AnyObject
    clearStatusItem.representedObject = clearStatusAction
    statusBarSubmenu.addItem(clearStatusItem)

    statusBarItem.submenu = statusBarSubmenu
    items.insert(statusBarItem, at: 3)
  }

  if device.runtime?.osType == .iOS {
    let pairItem = NSMenuItem.init(title: "Pair", action: nil, keyEquivalent: "")
    pairItem.indentationLevel = 1
    items.insert(pairItem, at: 1)
    let submenu = NSMenu.init()
    let runtimes: [Runtime] = TotalModel.default.runtimes(osType: .watchOS)
    var pairItemDic: [String: [NSMenuItem]] = [:]
    runtimes.forEach { (r) in
      var pairItems: [NSMenuItem] = []
      r.devices.forEach({ (watchDevice) in
        if watchDevice.pairUDID != nil {
          return
        }
        if device.pairs.contains(where: { $0.udid == watchDevice.udid }) {
          return
        }
        let action = DevicePairAction.init(device: device, watchDevice: watchDevice)
        let item = NSMenuItem.init(
          title: watchDevice.name, action: #selector(DeviceStateAction.perform), keyEquivalent: "")
        item.target = action as AnyObject
        item.representedObject = action
        pairItems.append(item)
      })
      if !pairItems.isEmpty {
        let titleItem = NSMenuItem(title: r.name, action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        pairItems.insert(titleItem, at: 0)
        pairItemDic[r.name] = pairItems
      }
    }
    pairItemDic.forEach { (_, pairItems) in
      pairItems.forEach({ (item) in
        submenu.addItem(item)
      })
    }
    pairItem.submenu = submenu
  }
  let actionHeader = NSMenuItem.init(title: "Simulator Action", action: nil, keyEquivalent: "")
  actionHeader.isEnabled = false
  items.insert(actionHeader, at: 0)
  return items
}

private func pairActionItems(_ device: Device) -> [NSMenuItem] {
  var items: [NSMenuItem] = []
  let item = NSMenuItem.init(title: "Paired Watches", action: nil, keyEquivalent: "")
  item.isEnabled = false
  items.append(item)
  device.pairs.forEach {
    let item = DeviceMenuItem.init($0)
    item.indentationLevel = 1
    items.append(item)
  }
  return items
}

protocol DeviceActionable {
  init(_ device: Device)
  var device: Device { get }
  var title: String { get }
  var icon: NSImage? { get }
  var isAvailable: Bool { get }
  func perform()
}

class DevicePairAction: DeviceActionable {
  required init(_ device: Device) {
    fatalError("init(coder:) has not been implemented")
  }

  let device: Device
  let watchDevice: Device
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?
  required init(device: Device, watchDevice: Device) {
    self.device = device
    self.watchDevice = watchDevice
    self.title = watchDevice.name
  }

  @objc func perform() {
    let targetWatch = watchDevice
    let targetPhone = device
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try targetWatch.pair(to: targetPhone)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
          BarManager.default.refresh()
        }
        ToastManager.shared.showToast(
          message: "Paired \(targetWatch.name) with \(targetPhone.name)", iconName: "applewatch")
      } catch {
        ToastManager.shared.showToast(
          message: "Failed to pair \(targetWatch.name)", iconName: "exclamationmark.triangle.fill")
      }
    }
  }
}

class DeviceUnpairAction: DeviceActionable {
  let device: Device
  let title: String
  var isAvailable: Bool {
    return device.pairUDID != nil
  }
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.title = "Unpair"
  }

  @objc func perform() {
    let targetDevice = device
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try targetDevice.unpair()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
          BarManager.default.refresh()
        }
        ToastManager.shared.showToast(
          message: "Unpaired \(targetDevice.name)", iconName: "applewatch.slash")
      } catch {
        ToastManager.shared.showToast(
          message: "Failed to unpair \(targetDevice.name)", iconName: "exclamationmark.triangle.fill")
      }
    }
  }

}

class DeviceStateAction: DeviceActionable {
  let device: Device
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    switch device.state {
    case .booted:
      self.title = "Shutdown"
    case .shutdown:
      self.title = "Boot"
    }
  }

  @objc func perform() {
    let targetState = device.state
    let targetDevice = device
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        switch targetState {
        case .booted:
          try targetDevice.shutdown()
          ToastManager.shared.showToast(
            message: "Shutdown \(targetDevice.name)", iconName: "power")
        case .shutdown:
          try targetDevice.boot()
          ToastManager.shared.showToast(
            message: "Booted \(targetDevice.name)", iconName: "iphone")
        }
      } catch {
        ToastManager.shared.showToast(
          message: error.localizedDescription, iconName: "exclamationmark.triangle.fill")
      }
    }
  }

}

class DeviceEraseAction: DeviceActionable {
  let device: Device
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.title = "Erase All content and setting..."
  }

  @objc func perform() {
    let alert: NSAlert = NSAlert()
    alert.messageText = String(format: "Are you sure you want to Erase '%@'?", device.name)
    let textView = NSTextView.init(frame: NSRect(x: 0, y: 0, width: 300, height: 45))
    textView.isEditable = false
    textView.drawsBackground = false
    let prefixStr =
      "This action will make device reset to its initial state (freeing ~\(device.formattedDataSize) of data).\n The device udid:\n"
    let udidStr = device.udid
    let att = NSMutableAttributedString(
      string: prefixStr + udidStr, attributes: [.foregroundColor: NSColor.textColor])
    att.addAttributes(
      [NSAttributedString.Key.font: NSFont.boldSystemFont(ofSize: 11)],
      range: NSRange(location: prefixStr.count, length: udidStr.count))
    textView.textStorage?.append(att)
    alert.accessoryView = textView
    alert.alertStyle = .critical
    alert.addButton(withTitle: "Erase")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    let response = alert.runModal()
    let deviceState = device.state
    if response == NSApplication.ModalResponse.alertFirstButtonReturn {
      let targetDevice = device
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try targetDevice.erase()
          if deviceState == .booted {
            try? targetDevice.boot()
          }
          DispatchQueue.main.async {
            BarManager.default.refresh(immediate: true)
            ToastManager.shared.showToast(
              message: "Erased \(targetDevice.name)", iconName: "trash")
          }
        } catch {
          DispatchQueue.main.async {
            ToastManager.shared.showToast(
              message: "Failed to erase \(targetDevice.name)", iconName: "exclamationmark.triangle")
          }
        }
      }
    }
  }
}

class DeviceDeleteAction: DeviceActionable {
  let device: Device
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.title = "Delete..."
  }

  @objc func perform() {
    let alert: NSAlert = NSAlert()
    alert.messageText = String(format: "Are you sure you want to delete '%@'?", device.name)
    let textView = NSTextView.init(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
    textView.isEditable = false
    textView.drawsBackground = false
    let prefixStr =
      "All of the installed content and settings in this simulator (\(device.formattedTotalSize)) will also be deleted.\n The device udid:\n"
    let udidStr = device.udid
    let att = NSMutableAttributedString(string: prefixStr + udidStr)
    att.addAttributes(
      [NSAttributedString.Key.font: NSFont.boldSystemFont(ofSize: 11)],
      range: NSRange(location: prefixStr.count, length: udidStr.count))
    textView.textStorage?.append(att)
    alert.accessoryView = textView
    alert.alertStyle = .critical
    alert.addButton(withTitle: "Delete")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    let response = alert.runModal()
    if response == NSApplication.ModalResponse.alertFirstButtonReturn {
      let targetDevice = device
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try targetDevice.delete()
          TotalModel.default.isForceUpdate = true
          BarManager.default.refresh(immediate: true)
          ToastManager.shared.showToast(
            message: "Deleted \(targetDevice.name)", iconName: "trash.fill")
        } catch {
          ToastManager.shared.showToast(
            message: "Failed to delete \(targetDevice.name)", iconName: "exclamationmark.triangle.fill")
        }
      }
    }
  }
}

class DeviceAppearanceAction: DeviceActionable {
  let device: Device
  let appearance: Device.Appearance
  let title: String
  var isAvailable: Bool {
    return device.state == .booted
  }
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.appearance = .light
    self.title = "Light Mode"
  }

  init(device: Device, appearance: Device.Appearance) {
    self.device = device
    self.appearance = appearance
    switch appearance {
    case .light:
      self.title = "Light Mode"
    case .dark:
      self.title = "Dark Mode"
    }
  }

  @objc func perform() {
    let targetDevice = device
    let targetAppearance = appearance
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try targetDevice.setAppearance(targetAppearance)
        let modeName = targetAppearance == .light ? "Light Mode" : "Dark Mode"
        ToastManager.shared.showToast(
          message: "\(targetDevice.name): Switched to \(modeName)",
          iconName: targetAppearance == .light ? "sun.max.fill" : "moon.fill")
      } catch {
        ToastManager.shared.showToast(
          message: "Failed to switch appearance", iconName: "exclamationmark.triangle.fill")
      }
    }
  }
}

class DeviceStatusBarAction: DeviceActionable {
  let device: Device
  let isOverride: Bool
  let title: String
  var isAvailable: Bool {
    return device.state == .booted
  }
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.isOverride = true
    self.title = "Clean Status Bar (9:41 AM, 100% Battery)"
  }

  init(device: Device, isOverride: Bool) {
    self.device = device
    self.isOverride = isOverride
    self.title =
      isOverride ? "Clean Status Bar (9:41 AM, 100% Battery)" : "Clear Status Bar Overrides"
  }

  @objc func perform() {
    let targetDevice = device
    let overrideBar = isOverride
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        if overrideBar {
          try targetDevice.overrideStatusBar()
          ToastManager.shared.showToast(
            message: "\(targetDevice.name): Clean Status Bar Applied", iconName: "clock.fill")
        } else {
          try targetDevice.clearStatusBar()
          ToastManager.shared.showToast(
            message: "\(targetDevice.name): Status Bar Overrides Cleared", iconName: "clock")
        }
      } catch {
        ToastManager.shared.showToast(
          message: "Failed to update status bar", iconName: "exclamationmark.triangle.fill")
      }
    }
  }
}

class DevicePinAction: DeviceActionable {
  let device: Device
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    let isPinned = FavoritesManager.shared.isPinned(device: device)
    self.title = isPinned ? "Unpin Simulator" : "Pin Simulator to Top"
    if #available(macOS 11.0, *) {
      self.icon = NSImage(
        systemSymbolName: isPinned ? "star.slash" : "star.fill", accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    FavoritesManager.shared.togglePin(device: device)
  }
}

class DeviceOpenURLAction: DeviceActionable {
  let device: Device
  let title: String = "Open URL / Deep Link..."
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
  }

  @objc func perform() {
    let alert = NSAlert()
    alert.messageText = "Open URL / Deep Link"
    alert.informativeText = "Enter a URL scheme or web address to open on '\(device.name)':"

    let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    inputTextField.placeholderString = "e.g. myapp://path or https://apple.com"

    if let lastURL = UserDefaults.standard.string(forKey: "iSimulator.lastOpenedURL") {
      inputTextField.stringValue = lastURL
    }

    alert.accessoryView = inputTextField
    alert.addButton(withTitle: "Open")
    alert.addButton(withTitle: "Cancel")

    NSApp.activate(ignoringOtherApps: true)
    DispatchQueue.main.async {
      alert.window.makeFirstResponder(inputTextField)
    }
    let response = alert.runModal()
    if response == .alertFirstButtonReturn {
      let urlString = inputTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if !urlString.isEmpty {
        UserDefaults.standard.set(urlString, forKey: "iSimulator.lastOpenedURL")
        let targetDevice = device
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            try targetDevice.openURL(urlString)
            ToastManager.shared.showToast(
              message: "\(targetDevice.name): Opened URL", iconName: "link")
          } catch {
            ToastManager.shared.showToast(
              message: "Failed to open URL", iconName: "exclamationmark.triangle.fill")
          }
        }
      }
    }
  }
}

class DeviceCopyUDIDAction: DeviceActionable {
  let device: Device
  let title: String = "Copy UDID"
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    if #available(macOS 11.0, *) {
      self.icon = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(device.udid, forType: .string)
    ToastManager.shared.showToast(
      message: "Copied UDID for \(device.name)", iconName: "doc.on.doc.fill")
  }
}

class DeviceScreenshotAction: DeviceActionable {
  let device: Device
  let title: String = "Take Screenshot (Copy)"
  var isAvailable: Bool {
    return device.state == .booted
  }
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    if #available(macOS 11.0, *) {
      self.icon = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    let targetDevice = device
    DispatchQueue.global(qos: .userInitiated).async {
      let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
        "iSimulator_screenshot_\(UUID().uuidString).png")
      _ = shell(
        "/usr/bin/xcrun", arguments: "simctl", "io", targetDevice.udid, "screenshot", tempURL.path)
      if let image = NSImage(contentsOf: tempURL) {
        DispatchQueue.main.async {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.writeObjects([image])
        }
        try? FileManager.default.removeItem(at: tempURL)
        ToastManager.shared.showToast(
          message: "\(targetDevice.name): Screenshot copied to clipboard",
          iconName: "camera.fill")
      } else {
        ToastManager.shared.showToast(
          message: "Failed to capture screenshot", iconName: "exclamationmark.triangle.fill")
      }
    }
  }
}

class DeviceCertificateAction: DeviceActionable {
  let device: Device
  let isRoot: Bool
  let title: String
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    self.isRoot = true
    self.title = "Install Root Certificate..."
  }

  init(device: Device, isRoot: Bool) {
    self.device = device
    self.isRoot = isRoot
    self.title = isRoot ? "Install Root Certificate..." : "Install Certificate..."
    if #available(macOS 11.0, *) {
      self.icon = NSImage(
        systemSymbolName: isRoot ? "checkmark.shield" : "doc.badge.plus",
        accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    DeviceCertificateAction.presentOpenPanelAndInstall(on: device, isRoot: isRoot)
  }

  private static func selectCertificateURLs(title: String, message: String) -> [URL]? {
    let panel = NSOpenPanel()
    panel.title = title
    panel.message = message
    panel.prompt = "Install"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true

    if #available(macOS 11.0, *) {
      var types: [UTType] = [.x509Certificate]
      for ext in ["cer", "crt", "pem", "der"] {
        if let utType = UTType(filenameExtension: ext) {
          types.append(utType)
        }
      }
      panel.allowedContentTypes = types
    } else {
      panel.allowedFileTypes = ["cer", "crt", "pem", "der"]
    }

    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, !panel.urls.isEmpty else { return nil }
    return panel.urls
  }

  static func presentOpenPanelAndInstall(on device: Device, isRoot: Bool) {
    DispatchQueue.main.async {
      let title = isRoot ? "Install Root Certificate" : "Install Certificate"
      let message =
        isRoot
        ? "Select trusted root certificate file(s) to install on '\(device.name)'"
        : "Select certificate file(s) to add to '\(device.name)' keychain"
      guard let selectedURLs = selectCertificateURLs(title: title, message: message) else {
        return
      }

      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try device.installCertificates(at: selectedURLs, isRoot: isRoot)
          let label =
            selectedURLs.count == 1
            ? selectedURLs[0].lastPathComponent
            : "\(selectedURLs.count) certificates"
          ToastManager.shared.showToast(
            message: "\(device.name): Installed \(label)",
            iconName: "checkmark.shield.fill")
        } catch {
          ToastManager.shared.showToast(
            message: error.localizedDescription,
            iconName: "exclamationmark.triangle.fill")
        }
      }
    }
  }

  static func presentOpenPanelAndInstallAll(isRoot: Bool) {
    DispatchQueue.main.async {
      let title =
        isRoot
        ? "Install Root Certificate on All Simulators"
        : "Install Certificate on All Simulators"
      let message =
        isRoot
        ? "Select trusted root certificate file(s) to install on all available simulators"
        : "Select certificate file(s) to add to all available simulators' keychains"
      guard let selectedURLs = selectCertificateURLs(title: title, message: message) else {
        return
      }

      DispatchQueue.global(qos: .userInitiated).async {
        TotalModel.default.update()
        let devices = TotalModel.default.runtimes.flatMap { $0.devices }
        guard !devices.isEmpty else {
          ToastManager.shared.showToast(
            message: "No simulators found", iconName: "exclamationmark.triangle.fill")
          return
        }

        let certLabel =
          selectedURLs.count == 1
          ? selectedURLs[0].lastPathComponent
          : "\(selectedURLs.count) certificates"
        ToastManager.shared.showToast(
          message: "Installing \(certLabel) on \(devices.count) simulators...",
          iconName: "checkmark.shield")

        var successCount = 0
        var lastError: Error?
        for device in devices {
          do {
            try device.installCertificates(at: selectedURLs, isRoot: isRoot, headless: true)
            successCount += 1
          } catch {
            lastError = error
          }
        }

        if successCount == devices.count {
          ToastManager.shared.showToast(
            message: "Installed \(certLabel) on all \(devices.count) simulators",
            iconName: "checkmark.shield.fill")
        } else if successCount > 0 {
          ToastManager.shared.showToast(
            message: "Installed \(certLabel) on \(successCount)/\(devices.count) simulators",
            iconName: "exclamationmark.triangle.fill")
        } else {
          ToastManager.shared.showToast(
            message: lastError?.localizedDescription ?? "Failed to install certificate",
            iconName: "exclamationmark.triangle.fill")
        }
      }
    }
  }
}

class DeviceResetKeychainAction: DeviceActionable {
  let device: Device
  let title: String = "Reset Keychain..."
  var isAvailable: Bool = true
  var icon: NSImage?

  required init(_ device: Device) {
    self.device = device
    if #available(macOS 11.0, *) {
      self.icon = NSImage(systemSymbolName: "key.slash", accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    let alert = NSAlert()
    alert.messageText = "Reset Keychain on '\(device.name)'?"
    alert.informativeText =
      "This will remove all installed certificates and keychain items on this simulator."
    alert.alertStyle = .warning
    alert.addButton(withTitle: "Reset")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn {
      let targetDevice = device
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try targetDevice.resetKeychain()
          ToastManager.shared.showToast(
            message: "\(targetDevice.name): Keychain reset", iconName: "key.fill")
        } catch {
          ToastManager.shared.showToast(
            message: error.localizedDescription, iconName: "exclamationmark.triangle.fill")
        }
      }
    }
  }
}

class DeviceCertificateDetailAction {
  let device: Device
  let certificate: Device.InstalledCertificate
  let title: String
  var icon: NSImage?

  init(device: Device, certificate: Device.InstalledCertificate) {
    self.device = device
    self.certificate = certificate
    let isExpired = certificate.notAfter.map { $0 < Date() } ?? false
    self.title = isExpired ? "\(certificate.commonName) (Expired)" : certificate.commonName
    if #available(macOS 11.0, *) {
      self.icon = NSImage(
        systemSymbolName: isExpired ? "exclamationmark.shield" : "checkmark.seal",
        accessibilityDescription: nil)
    }
  }

  @objc func perform() {
    let alert = NSAlert()
    alert.messageText = certificate.commonName

    var details = ["Simulator: \(device.name)"]
    if let notAfter = certificate.notAfter {
      let formatter = DateFormatter()
      formatter.dateStyle = .medium
      formatter.timeStyle = .short
      let status = notAfter < Date() ? " (Expired)" : ""
      details.append("Expires: \(formatter.string(from: notAfter))\(status)")
    }
    details.append("SHA-256: \(certificate.sha256Hex)")
    alert.informativeText = details.joined(separator: "\n")

    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Copy SHA-256")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertSecondButtonReturn {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(certificate.sha256Hex, forType: .string)
      ToastManager.shared.showToast(
        message: "Copied SHA-256 for \(certificate.commonName)", iconName: "doc.on.doc.fill")
    }
  }
}
