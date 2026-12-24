import ActivityKit
import Foundation
import SwiftUI

struct BandActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var isConnected: Bool
        /// Band battery 0–100, shown as a ring; nil until the band reports it.
        var battery: Int? = nil
        /// Whether a paired Mac is linked right now.
        var macConnected: Bool = false
        /// Icon key of the active mapping profile (ProfileIcon.swift); the Runes mark when nil.
        var profileIcon: String? = nil
        var score: ScoreActivityState? = nil
    }
    let startedAt: Date
}

/// A title and a line for a Live Activity alert, which lights the Lock Screen with a sound.
struct LiveAlert: Hashable, Sendable {
    var title: String
    var body: String
}

/// The players of a game being scored from the band.
struct ScoreActivityState: Codable, Hashable {
    var names: [String]
    var scores: [Int]
    /// The points as the game type reads them (tennis's 15, 30, 40, Ad); nil shows `scores`.
    var labels: [String]? = nil
    /// Games and sets won, shortened ("S1 G3"), and "Won" for the match's winner; empty
    /// for game types that don't count them.
    var standings: [String]? = nil
    /// Points each player still needs to win the game, near its end; 0 before then.
    var toGo: [Int]? = nil
    /// What a player's next point would win ("Game point"); empty unless it would.
    var pointNames: [String]? = nil
    /// Each player's index into `ScoreTint`.
    var tints: [Int] = []
    /// The player the band changes, when there are more than two.
    var selected: Int? = nil
}

/// The players' colours, each with the ink that reads on it. Score is the one place Runes
/// uses colour, so players can be told apart at a glance.
enum ScoreTint {
    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    /// Vermilion, cobalt, lime, lilac, amber, teal.
    private static let fills: [UInt32] = [0xFF5234, 0x2C4BFF, 0xC9F53A, 0xB79AFF, 0xFFC83D, 0x12C9AC]
    private static let inks: [UInt32] = [0x1F0600, 0xF3F5FF, 0x141A00, 0x150A33, 0x211500, 0x00201B]
    static func fill(_ tint: Int) -> Color { rgb(fills[abs(tint) % fills.count]) }
    static func ink(_ tint: Int) -> Color { rgb(inks[abs(tint) % inks.count]) }
}
