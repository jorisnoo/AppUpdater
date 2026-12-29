import Foundation

// macOS bsdtar can decompose accented names. Security checks the exact UTF-8
// spelling in CodeResources, even on normalization-insensitive volumes.
func restoreResourceNames(in app: URL) throws {
    guard let entries = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isRegularFileKey]) else {
        return
    }
    var candidates: [URL] = []
    var manifests: [URL] = []
    for case let entry as URL in entries {
        if entry.lastPathComponent.utf8.contains(where: { $0 >= 128 }) {
            candidates.append(entry)
        } else if entry.lastPathComponent == "CodeResources",
                  entry.deletingLastPathComponent().lastPathComponent == "_CodeSignature",
                  try entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            manifests.append(entry)
        }
    }
    guard !candidates.isEmpty else { return }

    // Treat manifests as untrusted. Use their paths only as dictionary keys,
    // never as filesystem paths. Swift string equality matches canonical forms.
    var names: [String: String] = [:]
    for manifest in manifests {
        let root = manifest.deletingLastPathComponent().deletingLastPathComponent()
        guard let data = try? Data(contentsOf: manifest),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let files = plist["files2"] as? [String: Any] else { continue }
        for path in files.keys where path.utf8.count < PATH_MAX && path.utf8.contains(where: { $0 >= 128 }) {
            var key = root.path
            for component in path.split(separator: "/") {
                key += "/" + component
                if component.utf8.contains(where: { $0 >= 128 }) { names[key] = String(component) }
            }
        }
    }

    // Rename children before their parents. Only change the spelling of a
    // single existing entry in its own directory. Signature checks still apply.
    for entry in candidates.reversed() {
        let current = entry.lastPathComponent
        guard let name = names[entry.path], name == current,
              !name.utf8.elementsEqual(current.utf8) else { continue }
        let parent = entry.deletingLastPathComponent().path
        guard renamex_np(parent + "/" + current, parent + "/" + name, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
