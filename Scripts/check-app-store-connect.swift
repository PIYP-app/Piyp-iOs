// Checks the App Store Connect key, the app and the team before a build is sent, because Xcode
// reports every problem with the same message. It prints neither the key nor what the account holds.
// Usage: swift Scripts/check-app-store-connect.swift <bundle identifier> <team>
import CryptoKit
import Foundation

struct Response: Decodable {
    struct Item: Decodable {
        struct Attributes: Decodable {
            var bundleId: String?
            var identifier: String?
            var seedId: String?
        }
        let attributes: Attributes
    }
    let data: [Item]
}

func fail(_ message: String) -> Never {
    print("::error::\(message)")
    exit(1)
}

func secret(_ name: String) -> String {
    let value = ProcessInfo.processInfo.environment[name] ?? ""
    if value.isEmpty { fail("The secret \(name) is missing.") }
    return value
}

let (bundleID, team) = (CommandLine.arguments[1], CommandLine.arguments[2])
let (keyID, issuerID) = (secret("ASC_KEY_ID"), secret("ASC_ISSUER_ID"))
if keyID.wholeMatch(of: #/[A-Z0-9]{10}/#) == nil {
    fail("ASC_KEY_ID should be 10 capital letters and digits, without spaces.")
}
if UUID(uuidString: issuerID) == nil {
    fail("ASC_ISSUER_ID should look like 12345678-1234-1234-1234-123456789012, without spaces.")
}
guard let key = try? P256.Signing.PrivateKey(pemRepresentation: secret("ASC_PRIVATE_KEY")) else {
    fail("ASC_PRIVATE_KEY is not the full text of the .p8 file, with its BEGIN and END lines.")
}

func encoded(_ data: Data) -> String {
    data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
}
let now = Int(Date.now.timeIntervalSince1970)
let header = #"{"alg":"ES256","kid":"\#(keyID)","typ":"JWT"}"#
let payload = #"{"iss":"\#(issuerID)","iat":\#(now),"exp":\#(now + 600),"aud":"appstoreconnect-v1"}"#
let content = encoded(Data(header.utf8)) + "." + encoded(Data(payload.utf8))
let token = try content + "." + encoded(key.signature(for: Data(content.utf8)).rawRepresentation)

func items(_ path: String, _ filter: String) async throws -> [Response.Item.Attributes] {
    var url = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/\(path)")!
    url.queryItems = [URLQueryItem(name: "filter[\(filter)]", value: bundleID)]
    var request = URLRequest(url: url.url!)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    switch (response as! HTTPURLResponse).statusCode {
    case 200: return try JSONDecoder().decode(Response.self, from: data).data.map(\.attributes)
    case 401: fail("Apple refuses the key. Check that ASC_KEY_ID, ASC_ISSUER_ID and ASC_PRIVATE_KEY go together, and that it is a team key.")
    case 403: fail("Apple accepts the key but not its role, or an agreement waits for a signature. The key needs the Admin role.")
    case let status: fail("App Store Connect answered \(status) for \(path).")
    }
}

// The filters also return identifiers that only start the same way.
guard let identifier = try await items("bundleIds", "identifier").first(where: { $0.identifier == bundleID }) else {
    fail("The App ID \(bundleID) does not exist in this account. Create it on developer.apple.com > Identifiers.")
}
if let seed = identifier.seedId, seed != team {
    fail("The App ID \(bundleID) belongs to another team than \(team), the one of the project.")
}
guard try await items("apps", "bundleId").contains(where: { $0.bundleId == bundleID }) else {
    fail("No app uses \(bundleID) in App Store Connect. Create it in Apps > + > New App.")
}
print("The key, the App ID, the team and the app are all there.")
