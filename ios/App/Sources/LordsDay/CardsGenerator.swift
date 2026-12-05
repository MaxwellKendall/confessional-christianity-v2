// The call that drafts cards from Sunday's notes (TKL-863, wired to Cognito in
// TKL-940): `POST /api/lords-day/cards` on the website (contract in
// src/lib/lordsDay/handler.ts), read as an NDJSON stream so cards appear as each
// page is read. The model key lives on the server; the app sends the photos (or
// typed notes) and a refreshed Cognito access token, and gets drafts back.
// Nothing here stores anything: the review (DomainKit's LordsDayReview) decides
// what is kept.
import Foundation
import OSLog
import DomainKit

enum CardsGeneratorError: Error, Equatable {
    /// The endpoint needs a signed-in account's token, and there is none.
    case accountNeeded
    case rateLimited
    case offline
    case failed
    /// The model had nothing usable to offer for this card; the original stays.
    case noCard
}

protocol CardsGenerator: Sendable {
    func draft(_ request: LordsDayCardsRequest) -> AsyncThrowingStream<LordsDayCardsEvent, Error>
    /// One replacement card, drafted from text already transcribed (TKL-1053).
    func redraft(_ request: LordsDayRedraftRequest) async throws -> DraftCardPayload
}

struct LiveCardsGenerator: CardsGenerator {
    private static let logger = Logger(subsystem: "com.confessionalchristianity.app", category: "lords-day")

    /// Release always hits the hosted endpoint; DEBUG allows `-LordsDayCardsEndpoint <url>`
    /// to point the simulator at a local dev server configured for the dev Cognito pool.
    static var endpoint: URL {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "LordsDayCardsEndpoint")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, let url = URL(string: raw) {
            return url
        }
        #endif
        return URL(string: "\(WebLinks.base)/api/lords-day/cards")!
    }

    static var redraftEndpoint: URL {
        URL(string: "\(endpoint.absoluteString)/redraft")!
    }

    /// Provides the signed-in session's Cognito access token (`forceRefresh` requests a fresh token after a 401).
    var accessToken: @Sendable (_ forceRefresh: Bool) async -> String? = { _ in nil }
    var session: URLSession = .shared

    func draft(_ request: LordsDayCardsRequest) -> AsyncThrowingStream<LordsDayCardsEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    #if DEBUG
                    if UserDefaults.standard.bool(forKey: "EsvOffline") { throw CardsGeneratorError.offline }
                    #endif
                    guard await NetworkConnectivity.shared.isOnline() else { throw CardsGeneratorError.offline }
                    guard let initialToken = await accessToken(false) else { throw CardsGeneratorError.accountNeeded }
                    let body = try request.body()
                    let startedAt = ContinuousClock.now
                    var (bytes, status) = try await post(body: body, token: initialToken)
                    if status == 401, let refreshed = await accessToken(true) {
                        (bytes, status) = try await post(body: body, token: refreshed)
                    }
                    switch status {
                    case 200: break
                    case 401: throw CardsGeneratorError.accountNeeded
                    case 429: throw CardsGeneratorError.rateLimited
                    default: throw CardsGeneratorError.failed
                    }
                    var firstCardSeconds: Double?
                    var cardCount = 0
                    for try await line in bytes.lines {
                        guard let event = try? LordsDayCardsEvent.parse(line: line) else { continue }
                        if case .card = event {
                            cardCount += 1
                            if firstCardSeconds == nil {
                                firstCardSeconds = Self.seconds(since: startedAt)
                            }
                        }
                        if case .done(let failedPages, _) = event {
                            let doneSeconds = Self.seconds(since: startedAt)
                            let cost = Self.parseCostUsd(from: line)
                            Self.logger.notice("draft done cards=\(cardCount) failedPages=\(failedPages.count) firstCardSec=\(firstCardSeconds ?? -1, format: .fixed(precision: 2)) doneSec=\(doneSeconds, format: .fixed(precision: 2)) costUsd=\(cost ?? -1, format: .fixed(precision: 5))")
                        }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost].contains(error.code) {
                    continuation.finish(throwing: CardsGeneratorError.offline)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func redraft(_ request: LordsDayRedraftRequest) async throws -> DraftCardPayload {
        guard await NetworkConnectivity.shared.isOnline() else { throw CardsGeneratorError.offline }
        guard let initial = await accessToken(false) else { throw CardsGeneratorError.accountNeeded }
        let body = try request.body()
        var (data, status) = try await postJSON(body: body, token: initial)
        if status == 401, let refreshed = await accessToken(true) {
            (data, status) = try await postJSON(body: body, token: refreshed)
        }
        switch status {
        case 200: break
        case 401: throw CardsGeneratorError.accountNeeded
        case 422: throw CardsGeneratorError.noCard
        case 429: throw CardsGeneratorError.rateLimited
        default: throw CardsGeneratorError.failed
        }
        struct Reply: Decodable { let card: DraftCardPayload }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw CardsGeneratorError.failed }
        return reply.card
    }

    private func postJSON(body: Data, token: String) async throws -> (Data, Int) {
        var http = URLRequest(url: Self.redraftEndpoint, timeoutInterval: 90)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        http.httpBody = body
        let (data, response) = try await session.data(for: http)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func post(body: Data, token: String) async throws -> (URLSession.AsyncBytes, Int) {
        var http = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        http.httpBody = body
        let (bytes, response) = try await session.bytes(for: http)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (bytes, status)
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: ContinuousClock.now)
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    private static func parseCostUsd(from line: String) -> Double? {
        struct DoneCost: Decodable { let costUsd: Double? }
        return (try? JSONDecoder().decode(DoneCost.self, from: Data(line.utf8)))?.costUsd
    }
}

/// `-LordsDayReplayDrafts YES` (DEBUG, TKL-1085): the tab's notes are "read" by replaying the
/// Smyrna draft instead of calling the cards endpoint, and only while online, refusing offline as
/// `LiveCardsGenerator` does. It needs no account, so capture isn't sent to Sign in first. The
/// offline capture → read later UI test uses it; in Release it is always off.
struct OnlineReplayGenerator: CardsGenerator {
    static var isOn: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "LordsDayReplayDrafts")
        #else
        false
        #endif
    }

    var base = FixtureCardsGenerator.smyrna

    func draft(_ request: LordsDayCardsRequest) -> AsyncThrowingStream<LordsDayCardsEvent, Error> {
        let base = base
        return AsyncThrowingStream { continuation in
            let task = Task {
                guard await NetworkConnectivity.shared.isOnline() else {
                    continuation.finish(throwing: CardsGeneratorError.offline)
                    return
                }
                do {
                    for try await event in base.draft(request) { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func redraft(_ request: LordsDayRedraftRequest) async throws -> DraftCardPayload {
        guard await NetworkConnectivity.shared.isOnline() else { throw CardsGeneratorError.offline }
        return try await base.redraft(request)
    }
}

/// Replays recorded drafts with a pause between pages: no network, no model. Screenshot
/// hooks use it, and so does the first-Sunday "Try it with a sample page" (TKL-1167), which
/// is why it ships in Release. `stopsAfter` ends the stream there and never finishes, to
/// show the review mid-fill.
struct FixtureCardsGenerator: CardsGenerator {
    var stopsAfter: Int?
    var delay: Duration = .milliseconds(450)
    var pages: [[DraftCardPayload]] = Self.sample
    var pageText: [String] = Self.sampleText
    /// What the notes say about the sermon, sent after the first page (TKL-1061).
    var sermon: SermonDetails?
    /// What the model "thinks" while reading each page, sent as thought events during the
    /// page's delay (TKL-1148; the same headings batch import's fixture uses).
    var thoughts: [String] = []
    /// A pause before each card, so they arrive one at a time (the first-Sunday sample, TKL-1167).
    var cardDelay: Duration = .zero
    /// Send each page's cards before its page event, as the server does since it streams cards
    /// while the model writes them (TKL-1228).
    var cardsBeforePage = false

    /// The Revelation 2:8-11 note behind the approved journal prototype (TKL-951),
    /// with a placeholder preacher the way TKL-1062's prototype shows it.
    static let smyrnaSermon = SermonDetails(title: "To the Church at Smyrna", preacher: "Rev. [Preacher]", passage: "Revelation 2:8-11", church: nil, serviceDate: nil)
    static let smyrna = FixtureCardsGenerator(
        delay: .milliseconds(150),
        pages: [[
            DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "The hatred of the world is part of our heritage with Christ (John 15:18-25)."),
            DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "“Do not fear”: Christ walks among his lampstands; he is with us in his Church."),
            DraftCardPayload(kind: "quote", page: 0, order: 2, text: "I see Christ wrestling there.", attribution: "Margaret Wilson"),
            DraftCardPayload(kind: "verse", page: 0, order: 3, reference: "Revelation 2:10", osis: "Rev.2.10"),
        ]],
        pageText: ["Revelation 2:8-11 To the Church at Smyrna\nThe hatred of the world is part of our heritage with Christ. Do not fear is a constant refrain in the Bible."],
        sermon: smyrnaSermon
    )

    /// The first-Sunday sample page (TKL-1167, design TKL-1166): Revelation 2:8-11, drafted
    /// into three cards while the drafting screen streams its thought headings.
    static let firstSunday = FixtureCardsGenerator(
        delay: .milliseconds(2800),
        pages: [[
            DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "True union with Christ is a matter of the heart, by the Spirit (Romans 2:28-29)."),
            DraftCardPayload(kind: "verse", page: 0, order: 1, reference: "Revelation 2:10", osis: "Rev.2.10"),
            DraftCardPayload(kind: "key_point", page: 0, order: 2, text: "“Do not fear”: Christ walks among his lampstands; he is with us in his Church."),
        ]],
        pageText: [FirstSundaySample.pageText],
        sermon: SermonDetails(title: "To the Church at Smyrna", preacher: nil, passage: "Revelation 2:8-11", church: nil, serviceDate: nil),
        thoughts: ["Reading the page", "Finding the passage", "The main points", "A verse he opened"],
        cardDelay: .milliseconds(1400)
    )

    /// What the model "read" on each page, so the drafting screen shows words and
    /// Try again is available in the fixture (TKL-1053).
    static let sampleText: [String] = [
        "Rom 8:28-30. All things work together for good \u{2014} not all things ARE good.\nGod's purpose decides what good means, not my circumstances.",
        "The golden chain: foreknew > predestined > called > justified > glorified.\nNo weak link, because God forged every one.",
        "Your worst day is not outside his purpose.",
    ]

    static let sample: [[DraftCardPayload]] = [
        [
            DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "God's purpose, not my circumstances, decides what is good."),
            DraftCardPayload(kind: "verse", page: 0, order: 1, reference: "Romans 8:28", osis: "Rom.8.28"),
        ],
        [
            DraftCardPayload(kind: "quote", page: 1, order: 0, text: "The golden chain has no weak link, because God forged every one.", attribution: "Rev. [your pastor]"),
            DraftCardPayload(kind: "key_point", page: 1, order: 1, text: "“Glorified” is in the past tense. Worship like it is already settled."),
        ],
        [
            DraftCardPayload(kind: "quote", page: 2, order: 0, text: "Your worst day is not outside his purpose.", attribution: "Rev. [your pastor]"),
        ],
    ]

    /// A fixture redraft: the next sample card of the same kind, so the review
    /// screen can be exercised without the network.
    func redraft(_ request: LordsDayRedraftRequest) async throws -> DraftCardPayload {
        try? await Task.sleep(for: delay)
        let all = Self.sample.flatMap { $0 }
        let candidates = request.kind.map { kind in all.filter { $0.kind == kind.rawValue } } ?? all
        guard let card = candidates.first(where: { card in
            !request.avoid.contains(card.text ?? card.reference ?? "")
        }) else { throw CardsGeneratorError.noCard }
        return card
    }

    func draft(_ request: LordsDayCardsRequest) -> AsyncThrowingStream<LordsDayCardsEvent, Error> {
        let pages = pages
        let pageText = pageText
        let sermon = sermon
        let stopsAfter = stopsAfter
        let delay = delay
        let thoughts = thoughts
        let cardDelay = cardDelay
        let cardsBeforePage = cardsBeforePage
        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.started(pages: pages.count))
                for (index, cards) in pages.enumerated() {
                    if thoughts.isEmpty {
                        try? await Task.sleep(for: delay)
                    } else {
                        for thought in thoughts {
                            continuation.yield(.thought(index, thought))
                            try? await Task.sleep(for: delay / thoughts.count)
                        }
                    }
                    if let stopsAfter, index >= stopsAfter {
                        // Mid-fill: stay open, as a slow page would.
                        try? await Task.sleep(for: .seconds(3600))
                        return
                    }
                    let sendCards = {
                        for card in cards {
                            if cardDelay > .zero { try? await Task.sleep(for: cardDelay) }
                            continuation.yield(.card(card))
                        }
                    }
                    if cardsBeforePage { await sendCards() }
                    continuation.yield(.page(
                        index,
                        cardCount: cards.count,
                        extractedText: pageText.indices.contains(index) ? pageText[index] : nil
                    ))
                    if index == 0, let sermon { continuation.yield(.sermon(0, sermon)) }
                    if !cardsBeforePage { await sendCards() }
                }
                continuation.yield(.done(failedPages: []))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
