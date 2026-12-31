//
//  LookupNetworkTests.swift
//  Pantry PingTests
//

import Foundation
import Testing
@testable import Pantry_Ping

// Answers a lookup instead of the internet.
nonisolated private final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Answer {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        var error: URLError.Code?
        var redirect: String?
        // How many times `body` is sent, a little apart, like a real download.
        var repeats = 1
    }

    // By web address, or by site. Changed only between lookups, by a suite that runs one test at a time.
    nonisolated(unsafe) static var answers: [String: Answer] = [:]
    nonisolated(unsafe) static var asked: [URL] = []
    nonisolated(unsafe) static var bytesSent = 0
    private let lock = NSLock()
    nonisolated(unsafe) private var isStopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { lock.withLock { isStopped = true } }

    override func startLoading() {
        let url = request.url!
        Self.asked.append(url)
        let answer = Self.answers[url.path()] ?? Self.answers[url.host()!] ?? Answer(error: .notConnectedToInternet)
        if let error = answer.error {
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        if let redirect = answer.redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: redirect)!), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        Thread.detachNewThread { [self] in
            for _ in 0..<answer.repeats {
                if lock.withLock({ isStopped }) { return }
                Self.bytesSent += answer.body.count
                client?.urlProtocol(self, didLoad: answer.body)
                if answer.repeats > 1 { Thread.sleep(forTimeInterval: 0.01) }
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return URLSession(configuration: configuration, delegate: SameSiteRedirects(), delegateQueue: nil)
    }()
}

@MainActor
@Suite(.serialized)
struct LookupNetworkTests {
    private let foodFacts = "world.openfoodfacts.org", usda = "api.nal.usda.gov"
    private let oats = Data(#"{"status":1,"product":{"product_name":"Oats","serving_quantity":"40","nutriments":{"energy-kcal_serving":"150"}}}"#.utf8)

    init() {
        FakeServer.answers = [:]
        FakeServer.asked = []
        FakeServer.bytesSent = 0
        FoodLookup.pausedUntil = [:]
    }

    private func lookup(_ barcode: String = "012345000065", key: String? = nil) async -> FoodLookup.Outcome {
        await FoodLookup.lookup(barcode, usdaKey: key, session: FakeServer.session)
    }

    // MARK: - The right reason

    @Test(arguments: [403, 429, 500, 503])
    func aServerErrorIsNotCalledOffline(status: Int) async {
        FakeServer.answers[foodFacts] = .init(status: status)
        #expect(await lookup() == .unavailable)
    }

    @Test(arguments: ["{broken", "", "<html>Sign in to this Wi-Fi</html>", "{}", #"{"error":"busy"}"#])
    func anUnreadableAnswerIsNotCalledOffline(body: String) async {
        FakeServer.answers = [foodFacts: .init(body: Data(body.utf8)), usda: .init(body: Data(body.utf8))]
        #expect(await lookup() == .unavailable)
        #expect(await lookup(key: "key") == .unavailable)
    }

    @Test func aRedirectToAnotherSiteIsNotFollowed() async {
        FakeServer.answers = [foodFacts: .init(status: 302, redirect: "https://example.com/"), "example.com": .init(body: oats)]
        #expect(await lookup() == .unavailable)
        #expect(FakeServer.asked.allSatisfy { $0.host() == foodFacts })
    }

    @Test(arguments: [URLError.Code.cannotParseResponse, .badServerResponse, .cannotDecodeContentData])
    func anAnswerIOSCannotReadIsNotCalledOffline(code: URLError.Code) async {
        FakeServer.answers[foodFacts] = .init(error: code)
        #expect(await lookup() == .unavailable)
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed])
    func noConnectionIsCalledOffline(code: URLError.Code) async {
        FakeServer.answers[foodFacts] = .init(error: code)
        #expect(await lookup() == .offline)
    }

    @Test func theOtherDatabaseStillDecides() async {
        // USDA refuses the key; Open Food Facts knows the food, doesn't know it, or can't be reached.
        FakeServer.answers = [usda: .init(status: 403), foodFacts: .init(body: oats)]
        guard case .found(let food) = await lookup(key: "key") else { Issue.record("Not found"); return }
        #expect(food.name == "Oats" && food.source == .openFoodFacts)
        FakeServer.answers[foodFacts] = .init(status: 404)
        #expect(await lookup(key: "key") == .notFound)
        FakeServer.answers[foodFacts] = nil
        #expect(await lookup(key: "key") == .unavailable)
    }

    // "No match" from one database says nothing while the other couldn't answer.
    @Test func aFoodIsNotCalledUnknownWhileADatabaseCouldNotAnswer() async {
        FakeServer.answers = [usda: .init(body: Data(#"{"foods":[]}"#.utf8)), foodFacts: .init(status: 500)]
        #expect(await lookup(key: "key") == .unavailable)
    }

    @Test func aRefusedKeyIsRememberedUntilUSDAAccepts() async {
        defer { UserDefaults.standard.removeObject(forKey: FoodLookup.keyRefusedKey) }
        FakeServer.answers = [usda: .init(status: 403), foodFacts: .init(body: oats)]
        _ = await lookup(key: "key")
        #expect(UserDefaults.standard.bool(forKey: FoodLookup.keyRefusedKey))
        FakeServer.answers[usda] = .init(body: Data(#"{"foods":[]}"#.utf8))
        _ = await lookup(key: "key")
        #expect(!UserDefaults.standard.bool(forKey: FoodLookup.keyRefusedKey))
    }

    @Test func aSiteThatAsksForAPauseIsNotAskedAgainMeanwhile() async throws {
        FakeServer.answers[foodFacts] = .init(status: 429, headers: ["Retry-After": "120"])
        #expect(await lookup() == .unavailable)
        #expect(await lookup() == .unavailable)
        #expect(FakeServer.asked.count == 1)
        let until = try #require(FoodLookup.pausedUntil[foodFacts])
        #expect(until.timeIntervalSinceNow > 100 && until.timeIntervalSinceNow <= 120)
        // Once the time is over, it is asked again.
        FoodLookup.pausedUntil[foodFacts] = .now
        _ = await lookup()
        #expect(FakeServer.asked.count == 2)
    }

    // MARK: - Oversized answers

    @Test func anOversizedAnswerStopsNearTheLimit() async throws {
        // 30 MB in all, without saying so first.
        FakeServer.answers[foodFacts] = .init(body: Data(repeating: 32, count: 100_000), repeats: 300)
        #expect(await lookup() == .unavailable)
        try await Task.sleep(for: .milliseconds(300))
        #expect(FakeServer.bytesSent < 3 * FoodLookup.maximumResponseBytes)
    }

    @Test func anAnswerThatSaysItIsTooBigIsNotRead() async throws {
        FakeServer.answers[foodFacts] = .init(body: Data(repeating: 32, count: 100_000), headers: ["Content-Length": "30000000"], repeats: 300)
        #expect(await lookup() == .unavailable)
        try await Task.sleep(for: .milliseconds(300))
        #expect(FakeServer.bytesSent < FoodLookup.maximumResponseBytes)
    }

    @Test(arguments: [0, 1])
    func theLimitItselfIsExact(over: Int) async {
        let filler = Data(repeating: 32, count: FoodLookup.maximumResponseBytes - oats.count + over)
        FakeServer.answers[foodFacts] = .init(body: oats + filler)
        let outcome = await lookup()
        if over == 0 {
            guard case .found = outcome else { Issue.record("Refused at the limit"); return }
        } else {
            #expect(outcome == .unavailable)
        }
    }

    @Test func leavingTheScreenStopsTheDownload() async throws {
        FakeServer.answers[foodFacts] = .init(body: Data(repeating: 32, count: 1000), repeats: 1000)
        let task = Task { await lookup() }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        _ = await task.value
        try await Task.sleep(for: .milliseconds(300))
        let sent = FakeServer.bytesSent
        try await Task.sleep(for: .milliseconds(300))
        #expect(sent > 0 && FakeServer.bytesSent == sent)
    }

    // MARK: - Short barcodes

    // Worked out by hand from the UPC-E rule, one for each way of leaving out zeros.
    @Test(arguments: [("04252614", "042100005264"), ("04963406", "049000006346"), ("01234505", "012000003455"), ("01234531", "012300000451"),
                      ("01234543", "012340000053"), ("01234565", "012345000065")])
    func aShortBarcodeIsTheSameProductAsItsLongForm(short: String, long: String) async throws {
        for form in [long, "0" + long, "00" + long] {
            #expect(FoodLookup.canonical(short) == FoodLookup.canonical(form))
        }
        #expect(FoodLookup.gtin14(short) == "00" + long)
        // Open Food Facts keeps the two forms as separate products, so both are asked for, short first.
        let paths = [short, long].map { "/api/v2/product/\($0).json" }
        FakeServer.answers = [paths[0]: .init(status: 404), paths[1]: .init(body: oats)]
        guard case .found = await lookup(short) else { Issue.record("Not found"); return }
        #expect(FakeServer.asked.map { $0.path() } == paths)

        FakeServer.asked = []
        FakeServer.answers[paths[0]] = .init(body: oats)
        guard case .found = await lookup(short) else { Issue.record("Not found"); return }
        #expect(FakeServer.asked.map { $0.path() } == [paths[0]])
    }

    @Test func aProductSavedInOneFormIsFoundInUSDAsOther() throws {
        let json = #"{"foods":[{"description":"OATS","gtinUpc":"049000006346"}]}"#
        #expect(try FoodLookup.parseUSDA(Data(json.utf8), barcode: "04963406") != nil)
    }

    // EAN-8 barcodes have 8 digits too, and codes with a wrong check digit mean nothing longer.
    @Test(arguments: ["96385074", "40170725", "20123451", "04252615", "12345670", "½½½½½½½½"])
    func otherEightDigitBarcodesStayAsTheyAre(code: String) {
        #expect(FoodLookup.canonical(code) == String(code.drop { $0 == "0" }))
        #expect(FoodLookup.gtin14(code) == "000000" + code)
    }

    @Test func aShortBarcodeInArabicDigitsIsTheSameProduct() {
        #expect(FoodLookup.canonical("٠٤٩٦٣٤٠٦") == FoodLookup.canonical("049000006346"))
    }
}
