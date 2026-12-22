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
        XCTAssertNil(PIN.lockout(afterFailures: 2))
        XCTAssertEqual(PIN.lockout(afterFailures: 3), 30)
        XCTAssertEqual(PIN.lockout(afterFailures: .max), 600, "a huge count hits the cap")
    }

    func testWrongGuessesLockThePadAndItOpensAgainAfterTheWait() throws {
        let now = TestSupport.morning
        let threshold = 3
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

    /// UX review A1: a wrong PIN says so in words, with the tries left
    /// before a wait (Rust's pin_tries_left and pin_lockout_seconds).
    func testAWrongPINSaysSoWithTheTriesLeft() {
        XCTAssertEqual(PIN.wrongMessage(afterFailures: 1), "That's not the PIN. 2 more tries before a 30-second wait.")
        XCTAssertEqual(PIN.wrongMessage(afterFailures: 2), "That's not the PIN. 1 more try before a 30-second wait.")
        XCTAssertEqual(PIN.wrongMessage(afterFailures: 4), "That's not the PIN. 1 more try before a 2-minute wait.")
        XCTAssertEqual(PIN.wrongMessage(afterFailures: 6), "That's not the PIN. 1 more try before a 10-minute wait.")
        XCTAssertEqual(PIN.wrongMessage(afterFailures: -3), PIN.wrongMessage(afterFailures: 0))
        XCTAssertEqual(PIN.waitWords(45), "a 45-second wait")
    }

    func testTheTriesLeftAreRustsRule() {
        XCTAssertEqual(pinTriesLeft(failures: 0), 3)
        XCTAssertEqual(pinTriesLeft(failures: 2), 1)
        XCTAssertEqual(pinTriesLeft(failures: 9), 1)
    }
}
