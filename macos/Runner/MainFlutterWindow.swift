import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // The ground of the opening, before Flutter has drawn anything.
    let ground = NSColor(
      srgbRed: 0x1B / 255.0, green: 0x25 / 255.0, blue: 0x83 / 255.0, alpha: 1)
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = ground
    self.contentViewController = flutterViewController
    self.backgroundColor = ground
    self.title = "KarlShare"
    self.contentMinSize = NSSize(width: 360, height: 560)
    let small = ProcessInfo.processInfo.environment["KS_SMALL"] != nil
    self.setContentSize(small ? NSSize(width: 800, height: 600) : NSSize(width: 1240, height: 820))
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
