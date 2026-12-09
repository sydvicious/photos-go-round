import CoreGraphics
import Foundation
import Testing

@testable import TinyCache

@Suite("A folder as a source of pictures")
struct FolderSourceTests {

    @Test("It finds the pictures in the folder and in every folder inside it")
    func isRecursive() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("top.jpg")
        try scratch.picture("inside/second.png")
        try scratch.picture("inside/deeper/third.jpg")

        let found = try FolderSource(folder: scratch.url).pictures(10)

        #expect(Set(found.map(\.lastPathComponent)) == ["top.jpg", "second.png", "third.jpg"])
    }

    @Test("It passes over files that are not pictures")
    func skipsOtherFiles() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("coin.jpg")
        try scratch.text("notes.txt")
        try scratch.text("inside/catalogue.csv")

        let found = try FolderSource(folder: scratch.url).pictures(10)

        #expect(found.map(\.lastPathComponent) == ["coin.jpg"])
    }

    @Test("It gives back no more than it was asked for, and no picture twice")
    func respectsTheCount() throws {
        let scratch = try ScratchFolder()
        let names = (1...6).map { "coin-\($0).jpg" }
        for name in names { try scratch.picture(name) }

        let found = try FolderSource(folder: scratch.url).pictures(4).map(\.lastPathComponent)

        #expect(found.count == 4)
        #expect(Set(found).count == 4)
        #expect(Set(found).isSubset(of: Set(names)))
    }

    @Test("Asked for none, it gives none")
    func askedForNone() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("coin.jpg")

        #expect(try FolderSource(folder: scratch.url).pictures(0).isEmpty)
    }

    @Test("A folder with no pictures in it gives none")
    func emptyFolder() throws {
        let scratch = try ScratchFolder()
        try scratch.text("notes.txt")

        #expect(try FolderSource(folder: scratch.url).pictures(5).isEmpty)
    }

    @Test("A folder that cannot be read is an error, not an empty answer")
    func missingFolder() throws {
        let scratch = try ScratchFolder()
        let missing = scratch.url.appending(path: "not-here", directoryHint: .isDirectory)

        #expect(throws: (any Error).self) {
            try FolderSource(folder: missing).pictures(1)
        }
    }

    @Test("Told not to look inside folders, it finds only the pictures at the top")
    func notRecursive() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("top.jpg")
        try scratch.picture("inside/second.png")

        let found = try FolderSource(folder: scratch.url, recursive: false).pictures(10)

        #expect(found.map(\.lastPathComponent) == ["top.jpg"])
    }

    @Test("It writes one of its pictures at the size that fits")
    func writesAPicture() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("pictures/coin.jpg", width: 800, height: 400)
        let written = scratch.url.appending(path: "written.jpg")

        let resize = try await FolderSource(folder: scratch.url.appending(path: "pictures"))
            .writePicture(fitting: CGSize(width: 40, height: 40), to: written)

        #expect(resize?.originalWidth == 800)
        let size = try #require(pixelSize(of: written))
        #expect(size.width == 40)
        #expect(size.height == 20)
    }

    @Test("A file that will not decode is passed over for one that will")
    func passesOverABadFile() async throws {
        let scratch = try ScratchFolder()
        try scratch.text("pictures/broken.jpg")
        try scratch.picture("pictures/coin.jpg")
        let folder = FolderSource(folder: scratch.url.appending(path: "pictures"))

        // Which of the two is tried first is chance; neither order may fail.
        for attempt in 0..<12 {
            let written = scratch.url.appending(path: "written-\(attempt).jpg")
            #expect(try await folder.writePicture(fitting: CGSize(width: 40, height: 40), to: written) != nil)
            #expect(pixelSize(of: written) != nil)
        }
    }

    @Test("A folder with nothing that decodes writes nothing, and says so")
    func nothingDecodes() async throws {
        let scratch = try ScratchFolder()
        try scratch.text("pictures/broken.jpg")
        let written = scratch.url.appending(path: "written.jpg")

        let resize = try await FolderSource(folder: scratch.url.appending(path: "pictures"))
            .writePicture(fitting: CGSize(width: 40, height: 40), to: written)

        #expect(resize == nil)
        #expect(pixelSize(of: written) == nil)
    }

    @Test("It counts the pictures in the folder and in every folder inside it, and nothing else")
    func countsItsPictures() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("top.jpg")
        try scratch.picture("inside/second.png")
        try scratch.picture("inside/deeper/third.jpg")
        try scratch.text("notes.txt")
        try scratch.text("inside/catalogue.csv")

        #expect(try FolderSource(folder: scratch.url).pictureCount() == 3)
    }

    @Test("Told not to look inside folders, it counts only the pictures at the top")
    func countsTheTopOnly() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("top.jpg")
        try scratch.picture("inside/second.png")

        #expect(try FolderSource(folder: scratch.url, recursive: false).pictureCount() == 1)
    }

    @Test("A folder with no pictures in it counts none")
    func countsNone() throws {
        let scratch = try ScratchFolder()
        try scratch.text("notes.txt")

        #expect(try FolderSource(folder: scratch.url).pictureCount() == 0)
    }

    @Test("A folder that cannot be read cannot be counted, which is not a count of none")
    func missingFolderIsNotCounted() throws {
        let scratch = try ScratchFolder()
        let missing = scratch.url.appending(path: "not-here", directoryHint: .isDirectory)

        #expect(throws: (any Error).self) {
            try FolderSource(folder: missing).pictureCount()
        }
    }

    @Test("Its count is remembered under the folder and whether it looks inside")
    func countName() throws {
        let scratch = try ScratchFolder()
        let coins = scratch.url.appending(path: "coins", directoryHint: .isDirectory)
        let stamps = scratch.url.appending(path: "stamps", directoryHint: .isDirectory)

        #expect(FolderSource(folder: coins).countName == FolderSource(folder: coins).countName)
        #expect(FolderSource(folder: coins).countName != FolderSource(folder: stamps).countName)
        #expect(FolderSource(folder: coins).countName != FolderSource(folder: coins, recursive: false).countName)
    }

    @Test("Writing a picture also says how many the folder holds, since it walked all of them")
    func writingCounts() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("pictures/top.jpg")
        try scratch.picture("pictures/inside/second.png")
        try scratch.picture("pictures/inside/deeper/third.jpg")
        try scratch.text("pictures/notes.txt")

        let picked = try await FolderSource(folder: scratch.url.appending(path: "pictures"))
            .writePictureAndCount(
                fitting: CGSize(width: 40, height: 40), to: scratch.url.appending(path: "written.jpg"))

        #expect(picked.resize != nil)
        #expect(picked.pictures == 3)
    }

    @Test("With nothing to write, it still says how many the folder holds")
    func writingNothingCounts() async throws {
        let scratch = try ScratchFolder()
        try scratch.text("empty/notes.txt")
        try scratch.text("undecodable/broken.jpg")
        let written = scratch.url.appending(path: "written.jpg")
        let box = CGSize(width: 40, height: 40)

        let empty = try await FolderSource(folder: scratch.url.appending(path: "empty"))
            .writePictureAndCount(fitting: box, to: written)
        // By its name `broken.jpg` is a picture, which is how a count is taken.
        let undecodable = try await FolderSource(folder: scratch.url.appending(path: "undecodable"))
            .writePictureAndCount(fitting: box, to: written)

        #expect(empty.resize == nil)
        #expect(empty.pictures == 0)
        #expect(undecodable.resize == nil)
        #expect(undecodable.pictures == 1)
    }

    // MARK: Where a picture came from

    @Test("A file's picture says it came from that file")
    func origin() async throws {
        let scratch = try ScratchFolder()
        let file = try scratch.picture("pictures/only.jpg")

        let resize = try await FolderSource(folder: scratch.url.appending(path: "pictures"))
            .writePicture(fitting: CGSize(width: 40, height: 40), to: scratch.url.appending(path: "written.jpg"))

        // The path walking the folder finds, which may be spelled through
        // `/private`: the same file either way.
        guard case .file(let path) = resize?.origin else {
            Issue.record("expected a file origin, got \(String(describing: resize?.origin))")
            return
        }
        #expect(URL(filePath: path).resolvingSymlinksInPath() == file.resolvingSymlinksInPath())
    }

    @Test("A file in the folder is written again from its path, at another size")
    func writtenAgain() async throws {
        let scratch = try ScratchFolder()
        let file = try scratch.picture("pictures/only.jpg", width: 400, height: 300)
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"))

        let resize = try await source.writePicture(
            .file(file.path(percentEncoded: false)), fitting: CGSize(width: 200, height: 200),
            to: scratch.url.appending(path: "written.jpg"))

        #expect(resize?.writtenWidth == 200)
        #expect(resize?.origin == .file(file.path(percentEncoded: false)))
    }

    @Test("A file outside the folder, or a photograph, is not this folder's to write again")
    func notWrittenAgain() async throws {
        let scratch = try ScratchFolder()
        let outside = try scratch.picture("elsewhere/other.jpg")
        _ = try scratch.picture("pictures/only.jpg")
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"))
        let box = CGSize(width: 40, height: 40)

        #expect(
            try await source.writePicture(
                .file(outside.path(percentEncoded: false)), fitting: box,
                to: scratch.url.appending(path: "a.jpg")) == nil)
        #expect(try await source.writePicture(.photo("ABC"), fitting: box, to: scratch.url.appending(path: "b.jpg")) == nil)
    }
}
