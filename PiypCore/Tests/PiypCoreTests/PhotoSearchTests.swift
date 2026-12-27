import Foundation
import Testing

@testable import PiypCore

struct PhotoSearchTests {
    private let search: PhotoSearch = {
        var search = PhotoSearch()
        search.add(label: "beach", photos: [1, 2, 3])
        search.add(label: "sunglasses", photos: [4])
        search.add(label: "sunset_sunrise", photos: [3])
        search.add(label: "castle", photos: [5])
        search.add(label: "horse", photos: [6])
        search.add(label: "tower", photos: [7])
        search.add(label: "camera", photos: [9])
        search.add(name: "Nice", photos: [2, 3])
        search.add(name: "Tours", photos: [8])
        search.add(name: "New York", photos: [4])
        search.add(name: "La Rochelle", photos: [1])
        search.add(name: "États-Unis", photos: [4])
        search.add(subject: "2024", photos: [1, 2])
        return search
    }()

    private func photos(_ text: String) -> Set<Int>? { search.photos(matching: text)?.photos }

    @Test func ignoresAccentsCapitalsAndPlurals() {
        #expect(photos("PLAGES") == [1, 2, 3])
        #expect(photos("chateau") == [5])
        #expect(photos("chevaux") == [6])
        #expect(photos("Etats unis") == [4])
    }

    @Test func everyWordHasToMatch() {
        #expect(photos("plage nice") == [2, 3])
        #expect(photos("photos de plage à Nice en 2024") == [2])
        #expect(photos("château nice") == [])
        #expect(photos("la rochelle") == [1])
        #expect(photos("appareil photo") == [9])
    }

    @Test func anExpressionIsNotItsWords() {
        #expect(photos("lunettes de soleil") == [4])
        #expect(photos("soleil") == [3])
        #expect(photos("coucher de soleil") == [3])
    }

    @Test func aCityKeepsItsPlural() {
        #expect(photos("tour") == [7])
        #expect(photos("tours") == [7, 8])
    }

    @Test func completesTheLastWord() {
        #expect(photos("pla") == [1, 2, 3])
        #expect(photos("new") == [4])
        #expect(photos("new yo") == [4])
        // A known word is not the beginning of another one, even without a photo.
        #expect(photos("chat") == [])
    }

    @Test func saysWhatItDoesNotKnow() {
        #expect(search.photos(matching: "plage zblorg")?.unknownWords == ["zblorg"])
        #expect(photos("plage zblorg") == [])
        #expect(search.photos(matching: " de la ") == nil)
        #expect(search.photos(matching: "") == nil)
    }

    @Test func theVocabularyIsComplete() {
        #expect(PhotoVocabulary.words.count == 1303)
        for (label, words) in PhotoVocabulary.words {
            #expect(!words.isEmpty && !words.contains(""), "\(label)")
        }
        #expect(PhotoSearch.title(ofLabel: "beach") == "plage")
    }
}

struct FindingsFileTests {
    private let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/findings.jsonl")

    @Test func keepsTheLastFindings() async throws {
        let file = FindingsFile(url: url)
        #expect(await file.load().isEmpty)
        try await file.append(["a": PhotoFindings(labels: ["cat"]), "b": PhotoFindings(labels: [])])
        try await file.append(["a": PhotoFindings(labels: ["dog"])])
        #expect(
            await FindingsFile(url: url).load()
                == ["a": PhotoFindings(labels: ["dog"]), "b": PhotoFindings(labels: [])])
    }

    @Test func survivesALineThatWasCut() async throws {
        let file = FindingsFile(url: url)
        try await file.append(["a": PhotoFindings(labels: ["cat"])])
        let data = try Data(contentsOf: url)
        try (data + Data(#"{"id":"b","find"#.utf8)).write(to: url)
        try await file.append(["c": PhotoFindings(labels: ["dog"])])
        #expect(Set(await file.load().keys) == ["a", "c"])
    }

    @Test func dropsTheLinesThatNoLongerCount() async throws {
        let file = FindingsFile(url: url)
        for label in ["cat", "dog", "bird", "fish"] { try await file.append(["a": PhotoFindings(labels: [label])]) }
        let before = try Data(contentsOf: url).count
        _ = await file.load()
        #expect(try Data(contentsOf: url).count < before)
        #expect(await file.load() == ["a": PhotoFindings(labels: ["fish"])])
    }
}
