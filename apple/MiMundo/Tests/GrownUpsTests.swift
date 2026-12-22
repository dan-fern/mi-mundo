import SwiftData
import XCTest
@testable import MiMundo

/// UX review A3/A4: a parent adds another grown-up with their own PIN, and
/// changes their own PIN. Requirements §2: any number of equal parents.
@MainActor
final class GrownUpsTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
        PIN.set("1234", on: family.parent)
    }

    func testASecondGrownUpGetsTheirOwnPIN() throws {
        let second = try XCTUnwrap(Profiles.addParent(name: "  Sam ", emoji: "🐻", pin: "5678", in: context))
        XCTAssertEqual(second.name, "Sam")
        XCTAssertTrue(second.isParent)
        XCTAssertEqual(PIN.attempt("5678", for: second, in: context), .accepted)
        XCTAssertEqual(PIN.attempt("1234", for: second, in: context), .wrong, "not the first parent's PIN")
        XCTAssertEqual(PIN.attempt("1234", for: family.parent, in: context), .accepted)
        let parents = try context.fetch(FetchDescriptor<Profile>()).filter(\.isParent)
        XCTAssertEqual(parents.count, 2)
    }

    func testAGrownUpNeedsANameAndAFourDigitPIN() {
        XCTAssertNil(Profiles.addParent(name: "   ", emoji: "🐻", pin: "5678", in: context))
        XCTAssertNil(Profiles.addParent(name: "Sam", emoji: "🐻", pin: "567", in: context))
        XCTAssertNil(Profiles.addParent(name: "Sam", emoji: "🐻", pin: "56a8", in: context))
        XCTAssertEqual(Profiles.cleanName("  Sam \n"), "Sam")
        XCTAssertNil(Profiles.cleanName(" "))
    }

    func testTheListPutsYouFirstAndLeavesOutKids() throws {
        let me = family.parent
        let older = Profile(name: "Ana", emoji: "🐻", role: .parent, createdAt: me.createdAt - 100)
        let kid = Profile(name: "Kit", emoji: "🦊", role: .child)
        let newer = Profile(name: "Sam", emoji: "🐼", role: .parent, createdAt: me.createdAt + 100)
        let list = Profiles.grownUps([newer, kid, me, older], me: me)
        XCTAssertEqual(list.map(\.name), [me.name, "Ana", "Sam"])
    }

    func testChangingAPINReplacesTheOldOneAndClearsALockout() {
        let me = family.parent
        for _ in 0..<3 { _ = PIN.attempt("0000", for: me, in: context, now: TestSupport.morning) }
        XCTAssertNotNil(me.pinLockedUntil)
        PIN.set("2468", on: me)
        XCTAssertNil(me.pinLockedUntil)
        XCTAssertEqual(PIN.attempt("1234", for: me, in: context, now: TestSupport.morning), .wrong)
        XCTAssertEqual(PIN.attempt("2468", for: me, in: context, now: TestSupport.morning), .accepted)
    }
}
