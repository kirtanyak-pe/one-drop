import AppKit
import SwiftUI

/// `OneDrop --selftest`: store and drop-reading checks in a throwaway folder (never the real shelf).
@MainActor
enum SelfTest {
    static func run() -> Bool {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("onedrop-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let dataDir = root.appendingPathComponent("data")
        let sample = root.appendingPathComponent("Quarterly report.pdf")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data("hello".utf8).write(to: sample)

        var ok = true
        func check(_ name: String, _ cond: Bool) {
            print(cond ? "pass" : "FAIL", name)
            ok = ok && cond
        }
        func pasteboard(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
            let pb = NSPasteboard.withUniqueName()
            pb.clearContents()
            fill(pb)
            return pb
        }

        let store = ShelfStore(directory: dataDir)
        check("starts empty", store.items.isEmpty)

        check("reads a file", store.ingest(pasteboard { $0.writeObjects([sample as NSURL]) }))
        check("file kept by reference", store.items.first?.kind == .file && store.items.first?.owned == false
              && store.items.first?.path == sample.standardizedFileURL.path)
        check("file name shown", store.items.first?.displayName == "Quarterly report.pdf")

        store.ingest(pasteboard { $0.writeObjects([URL(string: "https://www.example.com/docs/page")! as NSURL]) })
        check("reads a link", store.items.first?.kind == .link)
        check("link name without www", store.items.first?.displayName == "example.com/docs/page")

        store.ingest(pasteboard { $0.setString("https://github.com/someone", forType: .string) })
        check("bare address becomes a link", store.items.first?.kind == .link)

        store.ingest(pasteboard { $0.setString("Meeting notes\nsecond line", forType: .string) })
        check("reads text", store.items.first?.kind == .text && store.items.first?.displayName == "Meeting notes")
        check("text detail counts words", store.detail(store.items[0]) == "Text, 4 words")

        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 8, height: 8).fill(); image.unlockFocus()
        store.ingest(pasteboard { $0.writeObjects([image]) })
        let saved = store.items.first
        check("image data saved as an owned png", saved?.kind == .file && saved?.owned == true
              && saved?.path?.hasSuffix(".png") == true && fm.fileExists(atPath: saved?.path ?? ""))

        let count = store.items.count
        store.ingest(pasteboard { $0.writeObjects([sample as NSURL]) })
        check("same file twice is one item, moved to top", store.items.count == count
              && store.items.first?.path == sample.standardizedFileURL.path)

        check("empty pasteboard refused", !store.ingest(pasteboard { _ in }))

        if let owned = saved, let path = owned.path {
            store.remove([owned.id])
            check("removing an owned copy deletes it", !fm.fileExists(atPath: path))
        }
        check("removing a referenced file never deletes it", {
            guard let f = store.items.first(where: { $0.kind == .file }) else { return false }
            store.remove([f.id])
            return fm.fileExists(atPath: sample.path)
        }())

        store.ingest(pasteboard { $0.writeObjects([sample as NSURL]) })
        let renamed = root.appendingPathComponent("Quarterly report final.pdf")
        try? fm.moveItem(at: sample, to: renamed)
        let reloaded = ShelfStore(directory: dataDir)
        check("shelf survives a restart", reloaded.items.count == store.items.count)
        check("renamed file still found", reloaded.items.first?.path == renamed.standardizedFileURL.path)

        try? fm.removeItem(at: renamed)
        check("missing file reported", reloaded.detail(reloaded.items[0]) == "Missing, moved or deleted")
        check("missing file not dragged", reloaded.pasteboardWriter(reloaded.items[0]) == nil)

        reloaded.clear()
        check("clear empties the shelf", reloaded.items.isEmpty && ShelfStore(directory: dataDir).items.isEmpty)

        check("panel height grows then caps", T.panelHeight(items: 1) < T.panelHeight(items: 3)
              && T.panelHeight(items: 6) == T.panelHeight(items: 40))
        check("not a link: words with spaces", !ShelfStore.looksLikeLink("see https://x.com"))
        check("not a link: ftp", !ShelfStore.looksLikeLink("ftp://x.com/file"))
        // Browser pictures: a PNG saved under a .jpg name gets its real extension; drag-out carries the bytes.
        let pngData = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let liar = root.appendingPathComponent("pin.jpg")
        try? pngData.write(to: liar)
        let settled = ShelfStore.settle(liar)
        check("promised picture gets its real extension", settled?.pathExtension == "png"
              && fm.fileExists(atPath: settled?.path ?? ""))
        let empty = root.appendingPathComponent("empty.jpg")
        fm.createFile(atPath: empty.path, contents: Data())
        check("empty promised file refused", ShelfStore.settle(empty) == nil)
        let broken = root.appendingPathComponent("broken.jpg")
        try? Data("not a picture".utf8).write(to: broken)
        check("unreadable picture refused", ShelfStore.settle(broken) == nil)
        if let settled, let pi = ShelfStore.fileWriter(settled) as? NSPasteboardItem {
            check("picture drag-out carries file and image data", pi.types.contains(.fileURL)
                  && pi.types.contains(.png) && pi.types.contains(.tiff))
        } else { check("picture drag-out carries file and image data", false) }
        let docTypes = (ShelfStore.fileWriter(sample) as? NSPasteboardItem)?.types ?? []
        check("document drag-out is the file only", docTypes == [.fileURL])

        func shakes(_ xs: [CGFloat], step: TimeInterval) -> Bool {
            var d = ShakeDetector()
            return xs.enumerated().contains { d.add($0.element, at: Double($0.offset) * step) }
        }
        let quick: [CGFloat] = [0, 30, 60, 90, 60, 30, 0, 30, 60, 90, 60, 30, 0, 30, 60]
        check("quick shake opens the shelf", shakes(quick, step: 0.03))
        check("slow back-and-forth is not a shake", !shakes(quick, step: 0.3))
        check("small wobble is not a shake", !shakes([0, 10, 20, 10, 0, 10, 20, 10, 0, 10, 20], step: 0.03))
        check("one straight drag is not a shake", !shakes(stride(from: 0, to: 600, by: 20).map { CGFloat($0) }, step: 0.03))

        return ok
    }
}

/// `OneDrop --render <dir>`: the shelf's states as PNGs in light and dark, offline, from sample items
/// in a throwaway folder. Nothing on screen is captured.
@MainActor
enum Previews {
    static func render(to dir: URL) {
        _ = NSApplication.shared
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = fm.temporaryDirectory.appendingPathComponent("onedrop-render-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        func file(_ name: String, bytes: Int) -> URL {
            let u = tmp.appendingPathComponent(name)
            try? Data(count: bytes).write(to: u)
            return u
        }
        let folder = tmp.appendingPathComponent("Design handoff")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        func filledStore(_ name: String) -> ShelfStore {
            let s = ShelfStore(directory: tmp.appendingPathComponent(name))
            s.addFile(folder, owned: false)
            s.addFile(file("Gone.txt", bytes: 10), owned: false)
            s.addLink("https://www.figma.com/design/abc/One-Drop", title: "One Drop, shelf explorations")
            s.ingest({ let p = NSPasteboard.withUniqueName(); p.clearContents()
                p.setString("Ship the build before Friday and send the notes to the team", forType: .string); return p }())
            s.addFile(file("Quarterly revenue report, final version with appendix and sign-off.pdf", bytes: 2_400_000), owned: false)
            try? fm.removeItem(at: tmp.appendingPathComponent("Gone.txt"))
            return s
        }

        let empty = ShelfStore(directory: tmp.appendingPathComponent("empty"))
        let one = ShelfStore(directory: tmp.appendingPathComponent("one"))
        one.addFile(file("Invoice 2026-11.pdf", bytes: 184_000), owned: false)
        let few = filledStore("few")
        let target = filledStore("target")
        target.isTargeted = true

        for scheme in [ColorScheme.light, .dark] {
            let sx = scheme == .light ? "light" : "dark"
            save(empty, scheme, dir.appendingPathComponent("empty-\(sx).png"))
            empty.isTargeted = true
            save(empty, scheme, dir.appendingPathComponent("empty-hover-\(sx).png"))
            empty.isTargeted = false
            save(one, scheme, dir.appendingPathComponent("one-\(sx).png"))
            save(few, scheme, dir.appendingPathComponent("items-\(sx).png"))
            save(target, scheme, dir.appendingPathComponent("items-hover-\(sx).png"))
        }
        print("rendered to \(dir.path)")
    }

    private static func save(_ store: ShelfStore, _ scheme: ColorScheme, _ url: URL) {
        let bg = scheme == .dark ? Color(white: 0.17) : Color(white: 0.97)
        let view = ShelfView(store: store, onHide: {})
            .frame(height: T.panelHeight(items: store.items.count))
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: T.panelRadius, style: .continuous))
            .padding(T.l)
            .environment(\.colorScheme, scheme)
            .environment(\.isRendering, true)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
            print("could not render \(url.lastPathComponent)")
            return
        }
        try? png.write(to: url)
    }
}
