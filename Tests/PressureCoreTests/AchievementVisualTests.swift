import AppKit
import XCTest

@testable import PressureCore
@testable import PressureUI

final class AchievementVisualTests: XCTestCase {
  func testExportSamples() throws {
    guard let directory = ProcessInfo.processInfo.environment["PRESSURE_TEST_EXPORTS"] else {
      throw XCTSkip("Explicit local export directory required")
    }
    _ = NSApplication.shared
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    XCTAssertEqual(Achievement.catalog.count, 12)
    for item in Achievement.catalog {
      _ = try XCTUnwrap(AchievementCardRenderer.illustration(item), "Missing art: \(item.id)")
      XCTAssertNil(AchievementCardRenderer.png(item, award: nil, russian: true, dark: false))
      for ru in [true, false] {
        for dark in [true, false] {
          let award = AchievementAward(
            id: item.id, ruleVersion: 1, earnedAt: Date(timeIntervalSince1970: 1_780_000_000))
          let data = try XCTUnwrap(
            AchievementCardRenderer.png(item, award: award, russian: ru, dark: dark))
          let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
          XCTAssertEqual(bitmap.pixelsWide, 1080)
          XCTAssertEqual(bitmap.pixelsHigh, 1350)
          try data.write(
            to: URL(
              fileURLWithPath: directory
                + "/\(item.id)-\(ru ? "ru" : "en")-\(dark ? "dark" : "light").png"))
        }
      }
    }
    let window = AchievementWindow(language: InterfaceLanguage(russian: true))
    window.update(AchievementProgress(), reliable: true, error: false)
    window.window?.displayIfNeeded()
    XCTAssertTrue(window.window?.title.contains("Достижения") == true)
    let content = try XCTUnwrap(window.window?.contentView)
    content.layoutSubtreeIfNeeded()
    let scroll = try XCTUnwrap(content.subviews.first as? NSScrollView)
    let document = try XCTUnwrap(scroll.documentView)
    print("Collection document frame", document.frame, "fitting", document.fittingSize)
    XCTAssertGreaterThan(document.frame.height, 1400)
    let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: bitmap)
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
      to: URL(fileURLWithPath: directory + "/collection-layout.png"))
  }
}
