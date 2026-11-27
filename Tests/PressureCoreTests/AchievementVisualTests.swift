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
    let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
    let document = try XCTUnwrap(scroll.documentView)
    XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height)
    let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: bitmap)
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
      to: URL(fileURLWithPath: directory + "/collection-layout.png"))
  }

  func testShowcaseFiltersRecentAwardsAndScrollLayout() throws {
    _ = NSApplication.shared
    let controller = AchievementWindow(language: InterfaceLanguage(russian: true))
    let window = try XCTUnwrap(controller.window)
    window.setContentSize(NSSize(width: 880, height: 570))
    let content = try XCTUnwrap(window.contentView)
    let gallery = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
    let document = try XCTUnwrap(gallery.documentView)

    func visibleViews(_ view: NSView) -> [NSView] {
      view.isHidden ? [] : [view] + view.subviews.flatMap(visibleViews)
    }
    func texts(in view: NSView) -> [String] {
      visibleViews(view).compactMap { ($0 as? NSTextField)?.stringValue }
    }
    func button(_ title: String) throws -> NSButton {
      try XCTUnwrap(visibleViews(content).compactMap { $0 as? NSButton }.first { $0.title == title })
    }

    controller.update(AchievementProgress(), reliable: true, error: false)
    try button("Полученные").performClick(nil)
    XCTAssertTrue(texts(in: document).contains("Пока нет полученных достижений."))

    var mixed = AchievementProgress()
    let award = try XCTUnwrap(Achievement.catalog.first)
    mixed.loadSeconds = 7200
    mixed.awards = [AchievementAward(id: award.id, ruleVersion: 1, earnedAt: Date())]
    controller.update(mixed, reliable: true, error: false)
    XCTAssertTrue(texts(in: content).contains("1 из 12"))
    XCTAssertTrue(texts(in: document).contains(award.titleRU))
    XCTAssertFalse(texts(in: document).contains("Тихий час"))
    XCTAssertTrue(try button("Открыть карточку").isEnabled)
    XCTAssertTrue(try button(award.titleRU).isEnabled)

    try button("Закрытые").performClick(nil)
    XCTAssertFalse(texts(in: document).contains(award.titleRU))
    XCTAssertTrue(texts(in: document).contains("Тихий час"))
    XCTAssertFalse(visibleViews(document).compactMap { $0 as? NSButton }.contains {
      $0.title == "Открыть карточку"
    })
    try button("Вся коллекция").performClick(nil)
    content.layoutSubtreeIfNeeded()
    XCTAssertEqual(content.bounds.width, 880, accuracy: 1)
    XCTAssertTrue(texts(in: document).contains(award.titleRU))
    XCTAssertTrue(texts(in: document).contains("Тихий час"))
    XCTAssertEqual(document.frame.width, gallery.contentView.bounds.width, accuracy: 1)
    XCTAssertGreaterThan(document.frame.height, gallery.contentView.bounds.height)
  }
}
