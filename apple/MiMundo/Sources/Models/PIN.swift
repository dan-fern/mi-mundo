import CryptoKit
import Foundation
import LocalAuthentication
import MiMundoCore
import SwiftData

/// Parent PINs: 4 digits, stored as a salted SHA-256 hash, with an escalating
/// lockout after wrong guesses. This keeps kids out of parent mode on a
/// family iPad; it isn't meant to resist someone with developer tools.
enum PIN {
    static let length = 4

    enum Outcome: Equatable {
        case accepted
        case wrong
        case locked(until: Date)
    }

    static func isValid(_ pin: String) -> Bool {
        pin.count == length && pin.allSatisfy(\.isASCII) && pin.allSatisfy(\.isNumber)
    }

    /// Sets a new PIN and clears any lockout.
    static func set(_ pin: String, on profile: Profile) {
        precondition(isValid(pin))
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        profile.pinSalt = salt
        profile.pinHash = hash(pin, salt: salt)
        profile.failedPINAttempts = 0
        profile.pinLockedUntil = nil
    }

    /// How long to lock after this many wrong guesses in a row. The schedule
    /// is Rust's `pin_lockout_seconds`; a negative count counts as none.
    static func lockout(afterFailures failures: Int) -> TimeInterval? {
        pinLockoutSeconds(failures: UInt32(clamping: failures))
    }

    /// What the pad says after a wrong guess that didn't lock it (UX review
    /// A1): that it was wrong, and how many tries are left before a wait.
    /// The counts are Rust's `pin_tries_left` and `pin_lockout_seconds`.
    static func wrongMessage(afterFailures failures: Int) -> String {
        let count = UInt32(clamping: failures)
        let left = pinTriesLeft(failures: count)
        let wait = pinLockoutSeconds(failures: count.addingReportingOverflow(left).partialValue)
            .map(waitWords) ?? "a wait"
        let tries = left == 1 ? "1 more try" : "\(left) more tries"
        return "That's not the PIN. \(tries) before \(wait)."
    }

    /// When the PIN typed again isn't the one chosen.
    static let mismatchMessage = "Those didn't match. Enter the same 4 digits again."

    /// "a 30-second wait", "a 2-minute wait".
    static func waitWords(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        return whole >= 60 && whole % 60 == 0 ? "a \(whole / 60)-minute wait" : "a \(whole)-second wait"
    }

    /// Checks a PIN, counting wrong guesses and locking out as needed. The
    /// count and lock are saved, so restarting the app doesn't reset them.
    @MainActor
    static func attempt(_ pin: String, for profile: Profile, in context: ModelContext, now: Date = .now) -> Outcome {
        if let until = profile.pinLockedUntil, until > now {
            return .locked(until: until)
        }
        if matches(pin, for: profile) {
            profile.failedPINAttempts = 0
            profile.pinLockedUntil = nil
            context.saveOrRollback("PIN accepted")
            return .accepted
        }
        profile.failedPINAttempts += 1
        profile.pinLockedUntil = lockout(afterFailures: profile.failedPINAttempts).map { now + $0 }
        context.saveOrRollback("PIN rejected")
        return profile.pinLockedUntil.map { .locked(until: $0) } ?? .wrong
    }

    /// "Forgot PIN?": asks for the iPad's own Touch ID / Face ID / passcode.
    /// Returns true if the owner authenticated.
    @MainActor
    static func authenticateDeviceOwner() async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Reset the parent PIN for Mi Mundo"
            )
        } catch {
            return false
        }
    }

    private static func matches(_ pin: String, for profile: Profile) -> Bool {
        guard let salt = profile.pinSalt, let stored = profile.pinHash else { return false }
        return hash(pin, salt: salt) == stored
    }

    private static func hash(_ pin: String, salt: Data) -> Data {
        Data(SHA256.hash(data: salt + Data(pin.utf8)))
    }
}
