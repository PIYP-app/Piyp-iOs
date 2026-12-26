import Foundation
import Testing

@testable import PiypCore

@Suite struct ExistingPhotosTests {
    private let server = FakeWebDAVServer()
    private let store: WebDAVStore
    private let folder = RemotePath.server(["Private"])

    init() {
        store = WebDAVStore(
            client: WebDAVClient(
                account: WebDAVAccount(serverURL: URL(string: "https://dav.example.com/")!, username: "alex@example.com"),
                password: "secret", transport: server),
            folder: ["Private", "Piyp"], backoff: Backoff(maximumAttempts: 3) { _ in })
    }

    @Test func findsPhotosInSubfoldersButNotItsOwnBackup() async throws {
        await server.place(Data([1]), at: "/Private/2020/été/IMG_20200701_101112.jpg")
        await server.place(Data([1]), at: "/Private/2021/b.HEIC")
        await server.place(Data([1]), at: "/Private/notes.txt")
        await server.place(Data([1]), at: "/Private/._b.jpg")
        await server.place(Data([1]), at: "/Private/Piyp/2026/12/saved.heic")
        // The same folder given twice, once through its parent.
        let photos = try await ExistingPhotos.scan([folder, folder.appending("2020")], on: store)
        #expect(photos.map(\.id) == ["file:Private/2021/b.HEIC", "file:Private/2020/été/IMG_20200701_101112.jpg"])
    }

    @Test func scansManyFolders() async throws {
        for n in 0..<40 { await server.place(Data([1]), at: "/Private/a\(n)/b/c/\(n).jpg") }
        #expect(try await ExistingPhotos.scan([folder], on: store).count == 40)
    }

    @Test func recognisesLivePhotos() {
        let entries = [
            ("IMG_1.HEIC", 2_000_000), ("IMG_1.MOV", 3_000_000),
            ("IMG_2.JPG", 2_000_000), ("IMG_2.MOV", 90_000_000),
            ("IMG_3.MOV", 1_000_000),
        ].map { RemoteEntry(name: $0.0, isFolder: false, size: Int64($0.1), modified: nil) }
        let photos = ExistingPhotos.photos(in: folder, entries: entries)
        #expect(
            Dictionary(uniqueKeysWithValues: photos.map { ($0.files[0].path.name, $0.kind) })
                == ["IMG_1.HEIC": .livePhoto, "IMG_2.JPG": .photo, "IMG_2.MOV": .video, "IMG_3.MOV": .video])
    }

    private func photo(_ id: String, path: RemotePath, size: Int64 = 1, width: Int = 0, day: Double = 0) -> RemotePhoto {
        RemotePhoto(
            id: id, date: Date(timeIntervalSinceReferenceDate: day), kind: .photo, width: width, height: width,
            duration: 0, latitude: nil, longitude: nil, files: [.init(role: .original, path: path, size: size)])
    }

    @Test func mergesTheIndexWithTheFolders() {
        let read = folder.appending("read.jpg"), replaced = folder.appending("replaced.jpg")
        let shared = folder.appending("shared.jpg"), new = folder.appending("new.jpg")
        let catalog = [
            photo("file:read", path: read, width: 10, day: 5),
            photo("file:replaced", path: replaced, size: 1, width: 10),
            photo("file:deleted", path: folder.appending("deleted.jpg"), width: 10),
            photo("from-iphone", path: shared, width: 10, day: 9),
        ]
        let scanned = [
            photo("file:read", path: read), photo("file:replaced", path: replaced, size: 2),
            photo("file:shared", path: shared), photo("file:new", path: new, day: 1),
        ]
        let result = ExistingPhotos.merge(catalog: catalog, scanned: scanned)
        #expect(result.photos.map(\.id) == ["from-iphone", "file:read", "file:new", "file:replaced"])
        #expect(result.photos[1].width == 10)
        #expect(result.unread.map(\.id) == ["file:replaced", "file:new"])
    }

    @Test func findsAnExactCopyOnly() async throws {
        await server.place(Data("same".utf8), at: "/Private/a.jpg")
        await server.place(Data("diff".utf8), at: "/Private/b.jpg")
        let files = ExistingPhotos.filesBySize(try await ExistingPhotos.scan([folder], on: store))
        func copy(of content: String) async throws -> RemotePath? {
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try Data(content.utf8).write(to: url)
            return try await ExistingPhotos.copy(of: url, size: Int64(content.utf8.count), among: files, on: store)
        }
        #expect(try await copy(of: "same") == folder.appending("a.jpg"))
        #expect(try await copy(of: "none") == nil)
        #expect(try await copy(of: "longer") == nil)
    }
}

@Suite struct CaptureDateTests {
    private let paris = TimeZone(identifier: "Europe/Paris")!

    @Test(arguments: [
        ("IMG_20230812_184501.jpg", "2023-08-12T16:45:01Z"),
        ("2023-08-12 18.45.01.heic", "2023-08-12T16:45:01Z"),
        ("PXL_20230812.jpg", "2023-08-12T10:00:00Z"),
        ("Photo 2023-01-05.png", "2023-01-05T11:00:00Z"),
    ])
    func readsFileNames(name: String, expected: String) throws {
        #expect(CaptureDate.fromFileName(name, timeZone: paris) == (try Date(expected, strategy: .iso8601)))
    }

    @Test(arguments: ["IMG_0042.HEIC", "DSC20239999.jpg", "120230812.jpg", "20231345_101010.jpg"])
    func ignoresOtherNumbers(name: String) {
        #expect(CaptureDate.fromFileName(name, timeZone: paris) == nil)
    }

    @Test func readsEXIF() throws {
        let base = try Date("2023-08-12T16:45:01Z", strategy: .iso8601)
        #expect(CaptureDate.fromEXIF("2023:08:12 18:45:01", fraction: "250", offset: "+02:00", timeZone: .gmt)
            == base.addingTimeInterval(0.25))
        #expect(CaptureDate.fromEXIF("2023:08:12 18:45:01", fraction: nil, offset: nil, timeZone: paris) == base)
        // Taken in Tokyo without a time zone, read in Paris.
        #expect(CaptureDate.fromEXIF("2023:08:13 01:45:01", fraction: nil, offset: nil,
            satelliteDate: "2023:08:12", satelliteTime: "16:44:40.00", timeZone: paris) == base)
        // A position measured seven minutes earlier says nothing about the time zone.
        #expect(CaptureDate.fromEXIF("2023:08:12 18:45:01", fraction: nil, offset: nil,
            satelliteDate: "2023:08:12", satelliteTime: "16:38:00", timeZone: paris) == base)
        #expect(CaptureDate.fromEXIF("0000:00:00 00:00:00", fraction: nil, offset: nil) == nil)
    }
}
