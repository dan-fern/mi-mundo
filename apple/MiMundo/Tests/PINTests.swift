import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// Wiring only: the lockout schedule itself is tested in Rust
/// (`core/src/pin.rs`). These check the PIN pad really locks and unlocks.
@MainActor
final class PINTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }
    private var parent: Profile { family.parent }

    override func setUp() async throws {
        family = try Family()
        PIN.set("1234", on: parent)
    }

    func testTheWrapperAsksRust() {
        XCTAssertNil(PIN.lockout(afterFailures: -5))
        XCTAssertNil(PIN.lockout(afterFailures: Int(pinLockoutThreshold()) - 1))
        XCTAssertEqual(PIN.lockout(afterFailures: Int(pinLockoutThreshold())), pinLockoutSeconds(failures: pinLockoutThreshold()))
        XCTAssertNotNil(PIN.lockout(afterFailures: .max))
    }

    func testWrongGuessesLockThePadAndItOpensAgainAfterTheWait() throws {
        let now = TestSupport.morning
        let threshold = Int(pinLockoutThreshold())
        for _ in 1..<threshold {
            XCTAssertEqual(PIN.attempt("0000", for: parent, in: context, now: now), .wrong)
        }
        let wait = try XCTUnwrap(PIN.lockout(afterFailures: threshold))
        let until = now + wait
        XCTAssertEqual(PIN.attempt("0000", for: parent, in: context, now: now), .locked(until: until))
        // Even the right PIN is refused while locked.
        XCTAssertEqual(PIN.attempt("1234", for: parent, in: context, now: now + 1), .locked(until: until))
        // After the wait the right PIN gets in and clears the count.
        XCTAssertEqual(PIN.attempt("1234", for: parent, in: context, now: until + 1), .accepted)
        XCTAssertEqual(parent.failedPINAttempts, 0)
        XCTAssertNil(parent.pinLockedUntil)
    }
}
