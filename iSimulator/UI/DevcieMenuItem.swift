//
//  DevcieMenuItem.swift
//  iSimulator
//
//  Created by 靳朋 on 2017/11/10.
//  Copyright © 2017年 niels.jin. All rights reserved.
//

import Cocoa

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
