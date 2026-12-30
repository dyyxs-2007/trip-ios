import XCTest
@testable import TRIP

final class TripModelsTests: XCTestCase {
    func testTripLinkDecodesStringAndObjectUnion() throws {
        let json = """
        [
            "https://example.com/menu",
            {"url": "https://kyoto.travel", "title": "Official Kyoto Guide"}
        ]
        """.data(using: .utf8)!
        let links = try JSONDecoder().decode([TripLink].self, from: json)
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].url, "https://example.com/menu")
        XCTAssertNil(links[0].title)
        XCTAssertEqual(links[1].url, "https://kyoto.travel")
        XCTAssertEqual(links[1].displayTitle, "Official Kyoto Guide")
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

    func testServerURLNormalization() {
        XCTAssertEqual(TripURLResolver.normalizeServerURL("127.0.0.1:8088/")?.absoluteString, "http://127.0.0.1:8088")
        XCTAssertEqual(TripURLResolver.normalizeServerURL("trip.example.com/")?.absoluteString, "https://trip.example.com")
        XCTAssertEqual(TripURLResolver.assetURL(for: "/api/assets/foo.png", baseURL: URL(string: "https://trip.example.com"))?.absoluteString, "https://trip.example.com/api/assets/foo.png")
    }
}
