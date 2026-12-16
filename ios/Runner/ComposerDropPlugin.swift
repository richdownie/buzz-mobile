import Flutter
import UIKit
import UniformTypeIdentifiers
import os

/// Accepts files dragged onto the app (from Files, Photos, another app in
/// Split View, or the Mac desktop when running on Apple silicon) and hands
/// sandbox copies to the active Flutter composer. Drops are only accepted
/// while Dart reports a visible composer, and each drop carries the target
/// generation it started under so Dart can discard one that outlived it.
final class ComposerDropPlugin: NSObject, UIDropInteractionDelegate {
  static let directoryName = "composer-drops"
  /// Matches the composer's per-draft attachment limit.
  static let maxItemsPerDrop = 32
  /// Matches the upload limit for videos and generic files.
  static let maxFileBytes = 100 * 1024 * 1024
  static let maxDropBytes = 512 * 1024 * 1024

  private let channel: FlutterMethodChannel
  private var enabled = false
  private var generation = 0
  private var interaction: UIDropInteraction?
  private let log = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "xyz.block.buzz", category: "composer-drop")

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "buzz/composer_drop", binaryMessenger: messenger)
    super.init()
    Self.removeStaleDrops()
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setTarget" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let arguments = call.arguments as? [String: Any]
      self?.enabled = (arguments?["enabled"] as? Bool) ?? false
      self?.generation = (arguments?["generation"] as? Int) ?? 0
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    detach()
  }

  /// Installs the drop interaction on the scene's Flutter view, so drops onto
  /// native sheets presented above it are not taken by a covered composer.
  func attach(to controller: FlutterViewController) {
    detach()
    let interaction = UIDropInteraction(delegate: self)
    controller.view.addInteraction(interaction)
    self.interaction = interaction
  }

  func detach() {
    guard let interaction else { return }
    interaction.view?.removeInteraction(interaction)
    self.interaction = nil
  }

  // MARK: UIDropInteractionDelegate

  func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
    let accepts = enabled && session.items.contains { Self.fileType(for: $0.itemProvider) != nil }
    log.debug("drop offered accepts=\(accepts) items=\(session.items.count)")
    return accepts
  }

  func dropInteraction(
    _ interaction: UIDropInteraction,
    sessionDidUpdate session: UIDropSession
  ) -> UIDropProposal {
    UIDropProposal(operation: enabled ? .copy : .forbidden)
  }

  func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
    guard enabled else { return }
    let generation = self.generation
    let offered = session.items.map(\.itemProvider).compactMap { provider in
      Self.fileType(for: provider).map { (provider, $0) }
    }
    let accepted = offered.prefix(Self.maxItemsPerDrop)
    let group = DispatchGroup()
    let lock = NSLock()
    var files: [(index: Int, file: [String: String])] = []
    var failures = offered.count - accepted.count
    var budget = Self.maxDropBytes

    for (index, (provider, type)) in accepted.enumerated() {
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
        defer { group.leave() }
        // The provider deletes `url` when this returns, so copy now.
        let copied = url.flatMap { source -> [String: String]? in
          guard let size = Self.regularFileSize(source) else { return nil }
          lock.lock()
          let fits = size <= budget
          if fits { budget -= size }
          lock.unlock()
          return fits ? Self.copyIntoSandbox(source, provider: provider, type: type) : nil
        }
        lock.lock()
        if let copied {
          files.append((index, copied))
        } else {
          failures += 1
        }
        lock.unlock()
      }
    }

    group.notify(queue: .main) { [weak self] in
      let ordered = files.sorted { $0.index < $1.index }.map(\.file)
      guard let self, self.enabled, self.generation == generation else {
        ordered.forEach { Self.removeDrop(at: $0["path"]) }
        return
      }
      self.channel.invokeMethod(
        "didDrop",
        arguments: ["files": ordered, "failures": failures, "generation": generation])
    }
  }

  // MARK: Helpers

  /// The most specific file-backed type the provider offers. A web link, or
  /// text without a file name, is skipped even when titled, so a dragged
  /// sentence or Safari link does not turn into a .txt attachment.
  static func fileType(for provider: NSItemProvider) -> UTType? {
    let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
    let hasBinary = types.contains {
      $0.conforms(to: .data) && !$0.conforms(to: .text) && !$0.conforms(to: .url)
    }
    if !hasBinary {
      if types.contains(where: { $0.conforms(to: .url) && !$0.conforms(to: .fileURL) }) {
        return nil
      }
      let name = provider.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if name.isEmpty { return nil }
    }
    return types.first { $0.conforms(to: .data) && !$0.conforms(to: .url) }
  }

  /// The size of a non-empty regular file within the upload limit, or nil
  /// for directories, packages, symlinks and files too large to send.
  static func regularFileSize(_ url: URL) -> Int? {
    let values = try? url.resourceValues(
      forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard let values, values.isRegularFile == true, values.isSymbolicLink != true,
      let size = values.fileSize, size > 0, size <= maxFileBytes
    else { return nil }
    return size
  }

  /// A single path component safe to create inside a drop directory.
  static func safeFileName(_ raw: String?, fallback: String) -> String {
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let candidate = trimmed.isEmpty ? fallback : trimmed
    let cleaned = String(
      candidate.unicodeScalars.map { scalar -> Character in
        if scalar == "/" || scalar == ":" || CharacterSet.controlCharacters.contains(scalar) {
          return "_"
        }
        return Character(scalar)
      }
    ).trimmingCharacters(in: .whitespaces)
    if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "Dropped file" }
    // Leave room for an extension within the 255-byte file name limit.
    var bounded = cleaned
    while bounded.utf8.count > 200 { bounded.removeLast() }
    return bounded
  }

  private static func copyIntoSandbox(
    _ source: URL,
    provider: NSItemProvider,
    type: UTType
  ) -> [String: String]? {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory
      .appendingPathComponent(directoryName, isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    var name = safeFileName(
      provider.suggestedName, fallback: source.deletingPathExtension().lastPathComponent)
    let ext = source.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "") : source.pathExtension
    if !ext.isEmpty && (name as NSString).pathExtension.lowercased() != ext.lowercased() {
      name += ".\(ext)"
    }
    let destination = directory.appendingPathComponent(name, isDirectory: false)
    do {
      try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
      try fileManager.copyItem(at: source, to: destination)
    } catch {
      try? fileManager.removeItem(at: directory)
      return nil
    }
    let mimeType = UTType(filenameExtension: destination.pathExtension)?.preferredMIMEType
      ?? type.preferredMIMEType
      ?? "application/octet-stream"
    return ["path": destination.path, "name": name, "mimeType": mimeType]
  }

  /// Removes a copied file together with its per-drop directory.
  private static func removeDrop(at path: String?) {
    guard let path else { return }
    try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent())
  }

  /// Copies are owned by Dart and deleted once retained by the composer; this
  /// clears anything left behind by a process that was killed mid-drop.
  private static func removeStaleDrops() {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(directoryName, isDirectory: true)
    try? FileManager.default.removeItem(at: directory)
  }
}
