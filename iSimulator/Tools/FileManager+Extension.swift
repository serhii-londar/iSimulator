//
//  FileManager+Extension.swift
//  iSimulator
//

import Foundation

extension FileManager {
  /// Calculates the allocated (or logical) size of all regular files inside `url`,
  /// optionally skipping a top-level subdirectory named `excludedSubdir`.
  func directorySize(at url: URL, excluding excludedSubdir: String? = nil) -> UInt64 {
    guard fileExists(atPath: url.path) else { return 0 }
    let resourceKeys: Set<URLResourceKey> = [
      .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey,
    ]
    guard
      let enumerator = enumerator(
        at: url,
        includingPropertiesForKeys: Array(resourceKeys),
        options: [],
        errorHandler: { _, _ in true }
      )
    else {
      return 0
    }
    var total: UInt64 = 0
    let standardizedRoot = url.standardizedFileURL
    for case let fileURL as URL in enumerator {
      if let excludedSubdir = excludedSubdir,
        fileURL.lastPathComponent == excludedSubdir,
        fileURL.deletingLastPathComponent().standardizedFileURL == standardizedRoot
      {
        enumerator.skipDescendants()
        continue
      }
      guard let values = try? fileURL.resourceValues(forKeys: resourceKeys),
        values.isRegularFile == true
      else {
        continue
      }
      if let allocated = values.totalFileAllocatedSize {
        total += UInt64(allocated)
      } else if let fileSize = values.fileSize {
        total += UInt64(fileSize)
      }
    }
    return total
  }

  /// Creates or updates a symbolic link at `url` pointing to `destURL`.
  func createOrUpdateSymbolicLink(at url: URL, withDestinationURL destURL: URL) {
    if let destinationUrlPath = try? destinationOfSymbolicLink(atPath: url.path),
      destinationUrlPath == destURL.path
    {
      return
    }
    try? removeItem(at: url)
    try? createSymbolicLink(at: url, withDestinationURL: destURL)
  }
}
