import XCTest

final class PushTests: XCTestCase {
    func testTokenIsLowercaseHex() {
        XCTAssertEqual(PushToken.hex(Data([0x00, 0xAB, 0x0F, 0xFF])), "00ab0fff")
    }

    func testRegistrationBody() {
        let reg = PushRegistration(token: "ab12", environment: .sandbox, deviceName: "Paul’s iPhone")
        let body = reg.body
        XCTAssertEqual(Set(body.keys), ["token", "environment", "deviceName"])
        XCTAssertEqual(body["token"] as? String, "ab12")
        XCTAssertEqual(body["environment"] as? String, "sandbox")
        XCTAssertEqual(body["deviceName"] as? String, "Paul’s iPhone")
        XCTAssertEqual(PushRegistration.unregisterBody(token: "ab12") as? [String: String], ["token": "ab12"])
    }

    func testRootIdFromAlertPayload() {
        let info: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "t", "body": "b"], "badge": 2, "thread-id": "abcdef01"],
            "channelId": "c0ffee00-0000-0000-0000-000000000000", "rootId": "ABCDEF01",
        ]
        XCTAssertEqual(PushPayload.rootId(info), "ABCDEF01")
    }

    func testRootIdFallsBackToThreadId() {
        XCTAssertEqual(PushPayload.rootId(["aps": ["thread-id": "deadbeef"]]), "deadbeef")
    }

    func testBadgeOnlyAndBadIdsHaveNoRoute() {
        XCTAssertNil(PushPayload.rootId(["aps": ["badge": 3]]))
        XCTAssertNil(PushPayload.rootId(["rootId": ""]))
        XCTAssertNil(PushPayload.rootId(["rootId": "../etc"]))
        XCTAssertNil(PushPayload.rootId(["rootId": String(repeating: "a", count: 129)]))
        XCTAssertNil(PushPayload.rootId(["rootId": 5]))
    }

    func testActionTargetNeedsTheMessage() {
        let last = String(repeating: "a", count: 64)
        let info: [AnyHashable: Any] = ["rootId": "abcdef01", "lastId": last, "lastAt": "2026-10-11T00:00:00.000Z"]
        XCTAssertEqual(PushAction.target(info), .init(rootId: "abcdef01", lastId: last, lastAt: "2026-10-11T00:00:00.000Z"))
        XCTAssertNil(PushAction.target(["rootId": "abcdef01", "lastAt": "x"]))
        XCTAssertNil(PushAction.target(["rootId": "abcdef01", "lastId": "short", "lastAt": "x"]))
        XCTAssertNil(PushAction.target(["lastId": last, "lastAt": "x"]))
    }

    func testForegroundPresentation() {
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "aa"), .listOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "bb"), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: nil), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: nil, viewing: nil), .bannerAndSound)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "aa", suppressSound: true), .listOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: "bb", suppressSound: true), .bannerOnly)
        XCTAssertEqual(PushForeground.presentation(rootId: "aa", viewing: nil, suppressSound: true), .bannerOnly)
    }
}
