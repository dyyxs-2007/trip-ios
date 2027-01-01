import XCTest
@testable import TRIP

final class TripModelsTests: XCTestCase {
    func testTripLinkDecodesStringAndObjectUnionAndDetectsSchemes() throws {
        let json = """
        [
            "https://example.com/menu",
            {"url": "https://kyoto.travel", "title": "Official Kyoto Guide"},
            "maps://?daddr=34.9671,135.7727&dirflg=r",
            "tel:+81-75-641-7331",
            "mailto:concierge@hotelkanra.jp"
        ]
        """.data(using: .utf8)!
        let links = try JSONDecoder().decode([TripLink].self, from: json)
        XCTAssertEqual(links.count, 5)
        XCTAssertEqual(links[0].url, "https://example.com/menu")
        XCTAssertEqual(links[0].sfSymbol, "link")
        XCTAssertEqual(links[1].displayTitle, "Official Kyoto Guide")
        XCTAssertEqual(links[2].sfSymbol, "map.fill")
        XCTAssertEqual(links[2].displayTitle, "Apple Maps Route")
        XCTAssertEqual(links[3].sfSymbol, "phone.fill")
        XCTAssertEqual(links[3].displayTitle, "+81-75-641-7331")
        XCTAssertEqual(links[4].sfSymbol, "envelope.fill")
        XCTAssertEqual(links[4].displayTitle, "concierge@hotelkanra.jp")
    }

    func testPlaceReadDecodesUpstreamV150Payload() throws {
        let json = """
        {
            "id": 42,
            "user": "alice",
            "name": "Fushimi Inari Taisha",
            "lat": 34.9671,
            "lng": 135.7727,
            "place": "Kyoto, Japan",
            "category": {
                "id": 1,
                "name": "Culture",
                "image": "/favicon.png",
                "image_id": null,
                "color": "#6366F1"
            },
            "allowdog": false,
            "description": "Iconic vermilion torii gates.",
            "price": 0,
            "duration": 120,
            "visited": true,
            "favorite": true,
            "image": "/api/assets/abc.jpg",
            "image_id": 7,
            "gpx": null,
            "restroom": true,
            "links": ["https://inari.jp", {"url": "https://maps.google.com", "title": "Map"}],
            "trip_count": 2
        }
        """.data(using: .utf8)!

        let place = try JSONDecoder().decode(PlaceItem.self, from: json)
        XCTAssertEqual(place.id, 42)
        XCTAssertEqual(place.category.color, "#6366F1")
        XCTAssertEqual(place.links?.count, 2)
        XCTAssertEqual(place.tripCount, 2)
    }

    func testDayHeaderFormattingIncludesWeekday() {
        XCTAssertEqual(TripDateFormatting.dayHeaderDate("2026-11-12"), "Thu · 2026-11-12")
        XCTAssertNil(TripDateFormatting.dayHeaderDate(nil))
        XCTAssertEqual(TripDateFormatting.dayHeaderDate("custom-date"), "custom-date")
    }

    func testOfflineStoreMutationQueueCoalescesDuplicates() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("trip_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = OfflineStore(customRootURL: tmpDir)

        store.enqueueMutation(PendingMutation(kind: .itemComment(tripId: 1, dayId: 2, itemId: 3, comment: "First draft")))
        store.enqueueMutation(PendingMutation(kind: .itemComment(tripId: 1, dayId: 2, itemId: 3, comment: "Final note on train")))
        store.enqueueMutation(PendingMutation(kind: .tripNotes(tripId: 1, notes: "Updated trip memo")))

        let queued = store.loadPendingMutations()
        XCTAssertEqual(queued.count, 2)
        if case .itemComment(_, _, _, let comment) = queued.first(where: { $0.dedupKey == "item_comment_1_2_3" })?.kind {
            XCTAssertEqual(comment, "Final note on train")
        } else {
            XCTFail("Expected coalesced itemComment mutation")
        }
    }

    func testServerURLNormalization() {
        XCTAssertEqual(TripURLResolver.normalizeServerURL("127.0.0.1:8088/")?.absoluteString, "http://127.0.0.1:8088")
        XCTAssertEqual(TripURLResolver.normalizeServerURL("trip.example.com/")?.absoluteString, "https://trip.example.com")
        XCTAssertEqual(TripURLResolver.assetURL(for: "/api/assets/foo.png", baseURL: URL(string: "https://trip.example.com"))?.absoluteString, "https://trip.example.com/api/assets/foo.png")
    }
}
