import Foundation

/// One entry of a PROPFIND response.
public struct WebDAVEntry: Sendable, Hashable, Identifiable {
    public let url: URL
    public let isFolder: Bool
    /// Nil for folders, and for servers that do not report it.
    public let size: Int64?

    public var id: URL { url }
    public var name: String { url.lastPathComponent }
}

/// Reads a `207 Multi-Status` body. Servers choose their own namespace prefixes, so elements are
/// matched on namespace and local name.
final class WebDAVListingParser: NSObject, XMLParserDelegate {
    private static let namespace = "DAV:"

    private let baseURL: URL
    private var entries: [WebDAVEntry] = []
    private var text = ""
    private var href: String?
    private var size: Int64?
    private var isFolder = false

    private init(baseURL: URL) {
        self.baseURL = baseURL
    }

    /// - Parameter baseURL: address of the request, since servers usually answer with bare paths.
    static func parse(_ data: Data, baseURL: URL) throws -> [WebDAVEntry] {
        let delegate = WebDAVListingParser(baseURL: baseURL)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else { throw RemoteStoreError.notWebDAV }
        return delegate.entries
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        text = ""
        guard namespaceURI == Self.namespace else { return }
        switch name {
        case "response": (href, size, isFolder) = (nil, nil, false)
        case "collection": isFolder = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
        guard namespaceURI == Self.namespace else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href" where href == nil: href = value
        case "getcontentlength": size = Int64(value)
        case "response":
            if let href, let url = URL(string: href, relativeTo: baseURL)?.absoluteURL {
                entries.append(WebDAVEntry(url: url, isFolder: isFolder, size: isFolder ? nil : size))
            }
        default: break
        }
    }
}
