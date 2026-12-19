// Generated from motion/tokens.json. Do not edit.
import SwiftUI

nonisolated enum HouseMotion {
  static let durationFill: Double = 70
  static let durationInstant: Double = 100
  static let durationQuick: Double = 140
  static let durationEnter: Double = 180
  static let durationBase: Double = 240
  static let durationPop: Double = 400
  static let durationSweep: Double = 1200
  static let durationGlow: Double = 1300
  static let durationFall: Double = 1600
  static let durationHold: Double = 2600
  static let durationSway: Double = 4000
  static let staggerDigit: Double = 40
  static let staggerItem: Double = 35
  static let staggerWord: Double = 30
  static let staggerLine: Double = 60
  static let blurS: Double = 2
  static let blurM: Double = 4
  static let blurL: Double = 8
  static let blurXl: Double = 12
  static let distanceNudge: Double = 4
  static let distanceRise: Double = 10
  static let distanceShake: Double = 10
  static func easeOut(_ milliseconds: Double) -> Animation { .timingCurve(0.2, 0, 0, 1, duration: milliseconds / 1000) }
  static func easeIn(_ milliseconds: Double) -> Animation { .timingCurve(0.4, 0, 1, 1, duration: milliseconds / 1000) }
  static func easeInout(_ milliseconds: Double) -> Animation { .timingCurve(0.4, 0, 0.2, 1, duration: milliseconds / 1000) }
  static func easeGravity(_ milliseconds: Double) -> Animation { .timingCurve(0.333, 0, 0.667, 0.333, duration: milliseconds / 1000) }
  static var springBouncy: Animation { .interpolatingSpring(mass: 1, stiffness: 330, damping: 18) }
  static var springSoft: Animation { .interpolatingSpring(mass: 1, stiffness: 216, damping: 20.6) }
  static let reducedDuration: Double = 100
  static func swap(enter: Bool, reduced: Bool) -> Animation {
    if reduced { return easeInout(reducedDuration) }
    return enter ? easeOut(durationInstant) : easeIn(durationQuick)
  }
}
