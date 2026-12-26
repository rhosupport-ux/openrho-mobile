"""Temporary: every finger that lands is said out loud (window, view chain, all windows). Film build only, never merged."""
import sys
p = sys.argv[1] + "/ios/OpenCode/Core/TouchRecovery.swift"
s = open(p).read()
old = "    super.touchesBegan(touches, with: event)\n    sampler?.touched()\n"
assert s.count(old) == 1
new = old + '''    if let window = view as? UIWindow, let touch = touches.first {
      var next = touch.view
      var chain: [String] = []
      while let view = next, chain.count < 24 {
        chain.append("\\(type(of: view))\\(view.isUserInteractionEnabled ? "" : "{off}")")
        next = view.superview
      }
      let windows = (window.windowScene?.windows ?? []).map { "\\(type(of: $0)) level=\\($0.windowLevel.rawValue) hidden=\\($0.isHidden) takes=\\($0.isUserInteractionEnabled)" }
      let at = touch.location(in: window)
      NSLog("TOUCHPROBE at=(%.0f,%.0f) win=%@ chain=%@ all=%@", at.x, at.y, "\\(type(of: window))", chain.joined(separator: " < "), windows.joined(separator: " | "))
    }
'''
open(p, "w").write(s.replace(old, new))
