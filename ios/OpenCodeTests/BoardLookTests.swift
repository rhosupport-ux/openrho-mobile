import Testing
import UIKit
@testable import OpenCode

struct BoardLookTests {
  @Test func everyWorldHasItsSkyAndInkByDayAndAfterDark() {
    #expect(BoardWorld.all.count == 12)
    #expect(BoardWorld.all.first?.id == "rings")
    for part in BoardWorld.all.flatMap({ [$0.day, $0.night] }) {
      #expect(part.sky.count == 4)
      #expect(!part.dots.isEmpty)
    }
    #expect(BoardWorld.named("gone")?.id == "rings")
  }

  @Test func stillStandsStill() {
    #expect(BoardPace.still.speed == 0)
    #expect(BoardPace.fast.speed > BoardPace.slow.speed)
  }

  @MainActor @Test func theButtonsAreBlackUntilThePersonPicksSilver() {
    #expect(UITraitCollection().buttonLook == .black)
    func fill(_ look: ButtonLook, _ style: UIUserInterfaceStyle) -> CGFloat {
      var white: CGFloat = 0
      let traits = UITraitCollection { $0.buttonLook = look; $0.userInterfaceStyle = style }
      ThemePalette.uiSendButtonBackground.resolvedColor(with: traits).getWhite(&white, alpha: nil)
      return white
    }
    for style in [UIUserInterfaceStyle.light, .dark] {
      #expect(fill(.black, style) < 0.2)
      #expect(fill(.silver, style) > 0.7)
    }
  }
}
