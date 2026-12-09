import CoreGraphics
import Foundation
import ImageIO
import PhotosGoRoundAgentAPI
import Testing
import TinyCache

@testable import PhotosGoRoundWidgetSettings

@Suite("The preview's pictures, from the chosen sources through a cache of the app's own")
struct CachedPreviewPicturesTests {
    func pixels(of file: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    @Test("A folder's picture comes back as a file, made to fit the box")
    func fromAFolder() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)

        let file = try await CachedPreviewPictures(directory: cache.url)
            .next(from: [.folder(pictures.url.path(percentEncoded: false))], fitting: CGSize(width: 200, height: 200))

        let made = try #require(file)
        #expect(pixels(of: made) == CGSize(width: 200, height: 150))
    }

    @Test("A single file's picture comes back too, made to fit the box")
    func fromAFile() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        let moon = try pictures.picture("moon.png", width: 800, height: 600)
        let source = SourceSpec(kind: .file, locator: moon.path(percentEncoded: false))
        let box = CGSize(width: 200, height: 200)
        let preview = CachedPreviewPictures(directory: cache.url)

        // The first is cleared away as the next is taken, so each is looked
        // at while it is the one showing.
        let first = try #require(try await preview.first(from: [source], fitting: box))
        #expect(pixels(of: first) == CGSize(width: 200, height: 150))

        let next = try #require(try await preview.next(from: [source], fitting: box))
        #expect(pixels(of: next) == CGSize(width: 200, height: 150))
    }

    @Test("With bookmarks kept, a folder's picture comes through the one left for it")
    func throughABookmark() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("Coins/coin.png", width: 800, height: 600)
        let coins = pictures.url.appending(path: "Coins", directoryHint: .isDirectory)
        let bookmarks = BookmarkedSources(directory: cache.url.appending(path: "shared"))
        try bookmarks.leave(for: coins)

        let file = try await CachedPreviewPictures(directory: cache.url, bookmarks: bookmarks)
            .next(from: [.folder(coins.path(percentEncoded: false))], fitting: CGSize(width: 200, height: 200))

        #expect(pixels(of: try #require(file)) == CGSize(width: 200, height: 150))
    }

    @Test("Asked again, it gives another file, and the one before has gone")
    func oneAtATime() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png")
        let preview = CachedPreviewPictures(directory: cache.url)
        let sources = [SourceSpec.folder(pictures.url.path(percentEncoded: false))]
        let box = CGSize(width: 200, height: 200)

        let first = try #require(try await preview.next(from: sources, fitting: box))
        let second = try #require(try await preview.next(from: sources, fitting: box))

        #expect(first != second)
        #expect(!FileManager.default.fileExists(atPath: first.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: second.path(percentEncoded: false)))
    }

    @Test("A folder with no pictures in it has none to give")
    func emptyFolder() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()

        let file = try await CachedPreviewPictures(directory: cache.url)
            .next(from: [.folder(pictures.url.path(percentEncoded: false))], fitting: CGSize(width: 200, height: 200))

        #expect(file == nil)
    }

    @Test("A source counted for its row is remembered for the preview's picks, so it is counted once")
    func countedOnce() throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png")
        try pictures.picture("moon.png")
        let preview = CachedPreviewPictures(directory: cache.url)

        let count = try preview.count(of: .folder(pictures.url.path(percentEncoded: false)))

        #expect(count == 2)
        let remembered = RememberedCounts(file: cache.url.appending(path: "counts.json")).read()
        #expect(remembered.values.map(\.pictures) == [2])
    }

    @Test("A source counted at none is not remembered, and what was remembered of it goes")
    func countedAtNone() throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        let coin = try pictures.picture("coin.png")
        let preview = CachedPreviewPictures(directory: cache.url)
        let source = SourceSpec.folder(pictures.url.path(percentEncoded: false))
        #expect(try preview.count(of: source) == 1)

        try FileManager.default.removeItem(at: coin)

        #expect(try preview.count(of: source) == 0)
        #expect(RememberedCounts(file: cache.url.appending(path: "counts.json")).read().isEmpty)
    }

    @Test("A folder that was empty gives its first picture the next time it is asked")
    func emptyThenFilled() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        let preview = CachedPreviewPictures(directory: cache.url)
        let sources = [SourceSpec.folder(pictures.url.path(percentEncoded: false))]
        let box = CGSize(width: 200, height: 200)
        #expect(try await preview.next(from: sources, fitting: box) == nil)

        try pictures.picture("coin.png")

        #expect(try await preview.next(from: sources, fitting: box) != nil)
    }

    @Test("A kind of source the preview cannot read is passed over")
    func otherKinds() async throws {
        let cache = try ScratchFolder()

        let file = try await CachedPreviewPictures(directory: cache.url)
            .next(from: [SourceSpec(kind: .googleAlbum, locator: "G1")], fitting: CGSize(width: 200, height: 200))

        #expect(file == nil)
    }

    @Test("The picture it gave last can be had again at once, for the same sources and size")
    func last() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let preview = CachedPreviewPictures(directory: cache.url)
        let sources = [SourceSpec.folder(pictures.url.path(percentEncoded: false))]
        let box = CGSize(width: 200, height: 200)
        #expect(preview.last(for: sources, fitting: box) == nil)

        let file = try #require(try await preview.next(from: sources, fitting: box))

        #expect(preview.last(for: sources, fitting: box)?.lastPathComponent == file.lastPathComponent)
        #expect(preview.last(for: sources, fitting: CGSize(width: 100, height: 100)) == nil)
    }

    @Test("The first picture is from the first source that has one, and nothing is counted to get it")
    func first() async throws {
        let empty = try ScratchFolder()
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let preview = CachedPreviewPictures(directory: cache.url)

        let file = try await preview.first(
            from: [
                .folder(empty.url.path(percentEncoded: false)),
                .folder(pictures.url.path(percentEncoded: false)),
            ], fitting: CGSize(width: 200, height: 200))

        let made = try #require(file)
        #expect(pixels(of: made) == CGSize(width: 200, height: 150))
        #expect(
            !FileManager.default.fileExists(
                atPath: cache.url.appending(path: "counts.json").path(percentEncoded: false)))
    }

    @Test("With no source that has a picture there is no first picture")
    func noFirst() async throws {
        let empty = try ScratchFolder()
        let cache = try ScratchFolder()

        let file = try await CachedPreviewPictures(directory: cache.url)
            .first(from: [.folder(empty.url.path(percentEncoded: false))], fitting: CGSize(width: 200, height: 200))

        #expect(file == nil)
    }

    // MARK: The same picture again

    @Test("The picture showing is drawn again at another size, from the same file")
    func again() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let sources = [SourceSpec.folder(pictures.url.path(percentEncoded: false))]
        let preview = CachedPreviewPictures(directory: cache.url)
        let shown = try #require(try await preview.next(from: sources, fitting: CGSize(width: 200, height: 200)))

        let again = try #require(try await preview.again(shown, for: sources, fitting: CGSize(width: 400, height: 400)))

        #expect(pixels(of: again) == CGSize(width: 400, height: 300))
        #expect(TinyCache.origin(of: again) == TinyCache.origin(of: shown))
    }

    @Test("A picture whose origin is not known is not drawn again")
    func notAgain() async throws {
        let cache = try ScratchFolder()
        let preview = CachedPreviewPictures(directory: cache.url)

        #expect(
            try await preview.again(
                URL(filePath: "/nowhere/shown/0000000001-ABCD.jpg"), for: [.folder("/nowhere")],
                fitting: CGSize(width: 40, height: 40)) == nil)
    }
}
