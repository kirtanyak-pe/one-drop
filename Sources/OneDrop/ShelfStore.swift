import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

struct ShelfItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case file, link, text }

    var id = UUID()
    var kind: Kind
    var path: String?        // file: where it lives now
    var bookmark: Data?      // file: follows renames and moves
    var owned = false        // file: a copy One Drop saved (promise or image data); deleted on remove
    var link: String?
    var title: String?
    var text: String?
    var added = Date()

    var fileURL: URL? { path.map { URL(fileURLWithPath: $0) } }

    var displayName: String {
        switch kind {
        case .file:
            return fileURL.map { FileManager.default.displayName(atPath: $0.path) } ?? "File"
        case .link:
            if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
            guard let u = link.flatMap(URL.init(string:)) else { return link ?? "Link" }
            let host = (u.host ?? "").replacingOccurrences(of: "www.", with: "")
            let rest = u.path == "/" ? "" : u.path
            return host.isEmpty ? (link ?? "Link") : host + rest
        case .text:
            let line = (text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? "Text" : String(trimmed.prefix(120))
        }
    }
}

/// The shelf: what is parked, where it is saved, and how drops are read.
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    @Published var isTargeted = false
    @Published private(set) var thumbs: [UUID: NSImage] = [:]

    /// Called after a drop added something (the panel uses it to stay open).
    var onAdded: (() -> Void)?

    let directory: URL
    private var filesDir: URL { directory.appendingPathComponent("Files", isDirectory: true) }
    private var shelfFile: URL { directory.appendingPathComponent("shelf.json") }
    private let promiseQueue = OperationQueue()

    static let acceptedTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .string, .tiff, .png, NSPasteboard.PasteboardType("public.url-name")]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    static var defaultDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["ONEDROP_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("One Drop", isDirectory: true)
    }

    init(directory: URL = ShelfStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        load()
    }

    // MARK: Reading a drop

    /// Reads whatever the pasteboard carries into the shelf. Returns false when there was nothing usable.
    @discardableResult
    func ingest(_ pb: NSPasteboard) -> Bool {
        DiagLog.write("drop types: \((pb.types ?? []).map(\.rawValue).joined(separator: ", "))")
        // 1. Real files and folders (Finder, Desktop, most apps).
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            DiagLog.write("branch: file urls x\(urls.count)")
            for url in urls.reversed() { addFile(url, owned: false) }
            return true
        }

        let webURL = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?
            .first { !$0.isFileURL }

        // 2. File promises (images dragged out of browsers, Photos, Mail attachments), unless the promise is
        //    only a .webloc for a link: then the link itself is the better item.
        if let receivers = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !receivers.isEmpty, !Self.isOnlyLinkPromise(receivers) || webURL == nil {
            let dest = newOwnedFolder()
            DiagLog.write("branch: promise x\(receivers.count), types \(receivers.flatMap(\.fileTypes))")
            // Browsers often send the picture itself too. Keep it now: the drag pasteboard is gone by the
            // time a slow or broken promise finishes, and it is the fallback when the promise fails.
            let fallback = receivers.count == 1 ? Self.imageData(pb) : nil
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: dest, options: [:], operationQueue: promiseQueue) { url, error in
                    // Older-style promises (Chrome and others) report the name before the file is fully
                    // written, so wait for a complete, readable file before it goes on the shelf.
                    let ready = error == nil ? Self.settle(url) : nil
                    DiagLog.write("promise done: ext \(url.pathExtension), error \(error.map { "\($0)" } ?? "none"), ready \(ready != nil)")
                    DispatchQueue.main.async {
                        if let ready {
                            self.addFile(ready, owned: true)
                        } else if let fallback, let saved = self.saveImage(fallback, in: dest) {
                            DiagLog.write("promise fallback: saved image data")
                            self.addFile(saved, owned: true)
                        } else {
                            NSSound.beep()
                        }
                    }
                }
            }
            return true
        }

        // 3. A link.
        if let url = webURL {
            DiagLog.write("branch: link")
            let title = pb.string(forType: NSPasteboard.PasteboardType("public.url-name"))
            addLink(url.absoluteString, title: title == url.absoluteString ? nil : title)
            return true
        }

        // 4. Raw image data.
        if let data = Self.imageData(pb) {
            DiagLog.write("branch: image data")
            let folder = newOwnedFolder()
            if let saved = saveImage(data, in: folder) { addFile(saved, owned: true); return true }
            try? FileManager.default.removeItem(at: folder)
        }

        // 5. Text (a bare http(s) address counts as a link).
        if let raw = pb.string(forType: .string) {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return false }
            if Self.looksLikeLink(s) { addLink(s, title: nil) } else { add(ShelfItem(kind: .text, text: raw)) }
            return true
        }
        return false
    }

    // MARK: Received files

    /// Picture bytes on the pasteboard, in the best format offered (original JPEG/PNG/GIF/WebP before TIFF).
    static func imageData(_ pb: NSPasteboard) -> Data? {
        let preferred: [NSPasteboard.PasteboardType] = [
            .init(UTType.png.identifier), .init(UTType.jpeg.identifier), .init(UTType.gif.identifier),
            .init(UTType.webP.identifier), .init(UTType.heic.identifier), .tiff,
        ]
        for type in preferred {
            if let data = pb.data(forType: type), !data.isEmpty, imageType(of: data) != nil { return data }
        }
        return nil
    }

    /// The real image type of some bytes, read from the data itself (not from a file name).
    static func imageType(of data: Data) -> UTType? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let id = CGImageSourceGetType(src) as String? else { return nil }
        return UTType(id)
    }

    /// Saves picture bytes under a name whose extension matches their real format.
    func saveImage(_ data: Data, in folder: URL) -> URL? {
        guard var type = Self.imageType(of: data) else { return nil }
        var bytes = data
        if type == .tiff, let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) {
            bytes = png; type = .png   // screenshots and app pictures arrive as bulky TIFF
        }
        let ext = type.preferredFilenameExtension ?? "png"
        let url = folder.appendingPathComponent("Image \(Self.stamp()).\(ext)")
        guard (try? bytes.write(to: url)) != nil else { return nil }
        return url
    }

    /// Waits (up to ~6 s) until a promised file exists, is non-empty and has stopped growing, then makes
    /// sure it opens for anyone and that an image's extension matches what is really inside.
    /// Returns nil when the file never became usable. Runs off the main thread.
    static func settle(_ url: URL) -> URL? {
        let fm = FileManager.default
        var last = -1
        var stable = 0
        for _ in 0..<60 {
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
            if size > 0, size == last { stable += 1 } else { stable = 0 }
            if stable >= 2 { break }
            last = size
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard last > 0, fm.isReadableFile(atPath: url.path) else { return nil }
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(src) == nil,
           UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            return nil   // claims to be a picture but is not a readable one
        }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        return fixExtension(url)
    }

    /// Renames an image whose extension lies about its format (for example WebP saved as .jpg),
    /// which makes some apps refuse it. Non-images are left alone.
    static func fixExtension(_ url: URL) -> URL {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let id = CGImageSourceGetType(src) as String?, let real = UTType(id),
              let ext = real.preferredFilenameExtension else { return url }
        if let current = UTType(filenameExtension: url.pathExtension), current.conforms(to: real) { return url }
        let base = url.deletingPathExtension()
        var target = base.appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = URL(fileURLWithPath: base.path + " \(n)").appendingPathExtension(ext); n += 1
        }
        return (try? FileManager.default.moveItem(at: url, to: target)) != nil ? target : url
    }

    static func looksLikeLink(_ s: String) -> Bool {
        guard !s.contains(where: \.isWhitespace), let u = URL(string: s),
              let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), u.host != nil else { return false }
        return true
    }

    private static func isOnlyLinkPromise(_ receivers: [NSFilePromiseReceiver]) -> Bool {
        let types = receivers.flatMap(\.fileTypes).compactMap { UTType($0) }
        return !types.isEmpty && types.allSatisfy { $0.conforms(to: .internetLocation) || $0.conforms(to: .url) }
    }

    // MARK: Adding and removing

    func addFile(_ url: URL, owned: Bool) {
        let path = url.standardizedFileURL.path
        if let i = items.firstIndex(where: { $0.kind == .file && $0.path == path }) {
            bringToTop(i)
            return
        }
        let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        add(ShelfItem(kind: .file, path: path, bookmark: bookmark, owned: owned))
    }

    func addLink(_ link: String, title: String?) {
        if let i = items.firstIndex(where: { $0.kind == .link && $0.link == link }) {
            if let title { items[i].title = title }
            bringToTop(i)
            return
        }
        add(ShelfItem(kind: .link, link: link, title: title))
    }

    private func add(_ item: ShelfItem) {
        if item.kind == .text, let i = items.firstIndex(where: { $0.kind == .text && $0.text == item.text }) {
            bringToTop(i)
            return
        }
        items.insert(item, at: 0)
        loadThumb(for: item)
        save()
        onAdded?()
    }

    private func bringToTop(_ i: Int) {
        let item = items.remove(at: i)
        items.insert(item, at: 0)
        save()
        onAdded?()
    }

    func remove(_ ids: [UUID]) {
        let gone = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        for item in gone {
            thumbs[item.id] = nil
            deleteOwnedCopy(item)
        }
        save()
    }

    func clear() { remove(items.map(\.id)) }

    func items(for ids: [UUID]) -> [ShelfItem] { items.filter { ids.contains($0.id) } }

    private func deleteOwnedCopy(_ item: ShelfItem) {
        guard item.owned, let url = item.fileURL else { return }
        let folder = url.deletingLastPathComponent()
        // Only ever delete inside our own Files folder.
        guard folder.standardizedFileURL.path.hasPrefix(filesDir.standardizedFileURL.path + "/") else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Using items

    func exists(_ item: ShelfItem) -> Bool {
        guard item.kind == .file, let path = item.path else { return true }
        return FileManager.default.fileExists(atPath: path)
    }

    func open(_ ids: [UUID]) {
        for item in items(for: ids) {
            switch item.kind {
            case .file: if let u = item.fileURL, exists(item) { NSWorkspace.shared.open(u) }
            case .link: if let u = item.link.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
            case .text: copy([item.id])
            }
        }
    }

    func reveal(_ ids: [UUID]) {
        let urls = items(for: ids).filter { $0.kind == .file && exists($0) }.compactMap(\.fileURL)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    func copy(_ ids: [UUID]) {
        let writers = items(for: ids).compactMap(pasteboardWriter)
        guard !writers.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(writers)
    }

    func pasteboardWriter(_ item: ShelfItem) -> NSPasteboardWriting? {
        switch item.kind {
        case .file: return exists(item) ? item.fileURL.map(Self.fileWriter) : nil
        case .link: return item.link.flatMap(URL.init(string:)).map { $0 as NSURL }
        case .text: return item.text.map { $0 as NSString }
        }
    }

    /// A file for drag-out: its file URL (Finder, Mail, Slack, upload fields) and, for pictures, the image
    /// bytes too, so apps that only take image data (editors, chats, web pages) accept it as well.
    static func fileWriter(_ url: URL) -> NSPasteboardWriting {
        let pi = NSPasteboardItem()
        pi.setString(url.absoluteString, forType: .fileURL)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
           size > 0, size < 25_000_000, let data = try? Data(contentsOf: url) {
            pi.setData(data, forType: .init(type.identifier))
            if type != .tiff, let image = NSImage(data: data), let tiff = image.tiffRepresentation {
                pi.setData(tiff, forType: .tiff)
            }
        }
        return pi
    }

    // MARK: Details and pictures

    func detail(_ item: ShelfItem) -> String {
        switch item.kind {
        case .link:
            return item.link.flatMap(URL.init(string:))?.host?.replacingOccurrences(of: "www.", with: "") ?? "Link"
        case .text:
            let words = (item.text ?? "").split(whereSeparator: { $0.isWhitespace }).count
            return words == 1 ? "Text, 1 word" : "Text, \(words) words"
        case .file:
            guard let url = item.fileURL, exists(item) else { return "Missing, moved or deleted" }
            let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .isDirectoryKey])
            let type = values?.localizedTypeDescription ?? "File"
            if values?.isDirectory == true { return type }
            guard let size = values?.fileSize else { return type }
            return "\(type), \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
        }
    }

    func picture(_ item: ShelfItem) -> NSImage {
        if let thumb = thumbs[item.id] { return thumb }
        switch item.kind {
        case .file:
            guard let path = item.path, exists(item) else { return Self.symbol("questionmark.square.dashed") }
            return NSWorkspace.shared.icon(forFile: path)
        case .link: return Self.symbol("link")
        case .text: return Self.symbol("text.alignleft")
        }
    }

    static func symbol(_ name: String) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) ?? NSImage()
    }

    private func loadThumb(for item: ShelfItem) {
        guard item.kind == .file, let url = item.fileURL, exists(item) else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: T.thumb, height: T.thumb),
                                                   scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let image = rep?.nsImage else { return }
            DispatchQueue.main.async { self?.thumbs[item.id] = image }
        }
    }

    // MARK: Saving

    private func load() {
        guard let data = try? Data(contentsOf: shelfFile),
              var saved = try? JSONDecoder().decode([ShelfItem].self, from: data) else { return }
        for i in saved.indices where saved[i].kind == .file {
            guard let bookmark = saved[i].bookmark else { continue }
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale) {
                saved[i].path = url.standardizedFileURL.path
                if stale { saved[i].bookmark = try? url.bookmarkData() }
            }
        }
        items = saved
        items.forEach(loadThumb)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: shelfFile, options: .atomic)
    }

    // MARK: Helpers

    private func newOwnedFolder() -> URL {
        let url = filesDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: Date())
    }
}
