import Foundation
let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("opened")
try Data("opened".utf8).write(to: marker)
