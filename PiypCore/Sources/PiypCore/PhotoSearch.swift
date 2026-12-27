import Foundation

/// Finds photos from French words, such as "plage nice 2024". A photo has to match all of them.
///
/// Photos are positions in a list that belongs to the caller.
public struct PhotoSearch: Sendable {
    public struct Result: Sendable, Equatable {
        public let photos: Set<Int>
        /// Words that mean nothing here, and that explain why there is no photo.
        public let unknownWords: [String]
    }

    /// Too common to tell photos apart.
    private static let ignoredWords: Set<String> = [
        "a", "au", "aux", "avec", "d", "dans", "de", "des", "du", "en", "et", "l", "la", "le", "les", "ma", "mes", "mon",
        "par", "pres", "sur", "un", "une",
    ]

    /// Things, dates and kinds of photos. Singular words, separated by spaces.
    private var subjects: [String: Set<Int>] = [:]
    /// Places, people and albums. Their words stay as they are: Tours is not a tower.
    private var names: [String: Set<Int>] = [:]

    /// Knows every word for what iOS recognises, even without a photo of it. Otherwise "chat" would show
    /// castles ("château") to someone who has no photo of a cat.
    public init() {
        for word in PhotoVocabulary.words.values.joined() { add(subject: word, photos: []) }
    }

    // MARK: - Filling

    /// - Parameter label: an identifier of the Vision framework.
    public mutating func add(label: String, photos: some Sequence<Int>) {
        let photos = Set(photos)
        // One that a later iOS adds still answers to its English name.
        for word in PhotoVocabulary.words[label] ?? [label] { add(subject: word, photos: photos) }
    }

    public mutating func add(subject: String, photos: some Sequence<Int>) {
        let key = Self.key(Self.words(of: subject).map(Self.singular))
        if !key.isEmpty { subjects[key, default: []].formUnion(photos) }
    }

    public mutating func add(name: String, photos: some Sequence<Int>) {
        let key = Self.key(Self.words(of: name))
        if !key.isEmpty { names[key, default: []].formUnion(photos) }
    }

    /// The French name of what iOS recognised.
    public static func title(ofLabel label: String) -> String? { PhotoVocabulary.words[label]?.first }

    // MARK: - Searching

    /// Nil when the text holds nothing to search for.
    public func photos(matching text: String) -> Result? {
        var words = Self.words(of: text)
        // "Photos de plage" means "plage", but "appareil photo" is a thing.
        if words.count > 1, ["photo", "photos", "image", "images"].contains(words[0]) { words.removeFirst() }
        guard !words.isEmpty else { return nil }

        var found: Set<Int>?
        var unknown: [String] = []
        var start = 0
        while start < words.count {
            // The longest expression first: "lunettes de soleil" is neither glasses nor the sun.
            var end = words.count
            while end > start {
                if let photos = photos(for: Array(words[start..<end]), isComplete: end < words.count) {
                    found = found?.intersection(photos) ?? photos
                    break
                }
                end -= 1
            }
            if end == start {
                unknown.append(words[start])
                end += 1
            }
            start = end
        }
        return Result(photos: unknown.isEmpty ? found ?? [] : [], unknownWords: unknown)
    }

    /// Nil when nothing has that name.
    /// - Parameter isComplete: false when the person may still be typing the last word.
    private func photos(for words: [String], isComplete: Bool) -> Set<Int>? {
        let name = Self.key(words)
        let subject = Self.key(words.map(Self.singular))
        // The first words are enough for a place: "new york" or "rio".
        var matches = names.filter { $0.key == name || $0.key.hasPrefix(name + " ") }.map(\.value)
        if let photos = subjects[subject] { matches.append(photos) }
        if matches.isEmpty, !isComplete, name.count >= 2 {
            matches = names.filter { $0.key.hasPrefix(name) }.map(\.value)
                + subjects.filter { $0.key.hasPrefix(name) }.map(\.value)
        }
        return matches.isEmpty ? nil : matches.reduce(into: []) { $0.formUnion($1) }
    }

    // MARK: - Words

    /// Without accents, capitals, punctuation, nor the words that say nothing.
    static func words(of text: String) -> [String] {
        text.lowercased()
            .replacing("œ", with: "oe").replacing("æ", with: "ae")
            .folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !ignoredWords.contains($0) }
    }

    /// Removes the mark of most French plurals. The result may not be a word: it is only compared with others.
    static func singular(_ word: String) -> String {
        word.count > 3 && (word.hasSuffix("s") || word.hasSuffix("x")) ? String(word.dropLast()) : word
    }

    private static func key(_ words: [String]) -> String { words.joined(separator: " ") }
}
